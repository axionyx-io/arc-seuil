# frozen_string_literal: true

# « Qui est sur site » en temps réel (REC-02, PERF-04). Le canal ne transporte AUCUNE donnée de visiteur : il signale
# seulement qu'un passage a changé ; la vue relit alors GET /app/presence, qui applique les mêmes autorisations.
# Abonnement : site desservi par l'entité de la session, permission presence.read_all ou presence.read_own.
# - presence.read_all : flux de l'entité courante, plus ceux des entités d'un accueil commun partagé (Q-L2-1) pour
#   qui a aussi registry.read_site ;
# - presence.read_own seul (hôte) : flux de SES visiteurs uniquement (aucun signal des arrivées des autres hôtes), plus,
#   pour un assistant (NOT-05), les flux des hôtes qui lui délèguent, revérifiés comme le reste (délégation retirée,
#   hôte ou assistant parti de l'entité : flux coupé au plus tard 60 s après).
# Les droits sont revérifiés toutes les 60 s et dès qu'un administrateur change le partage du registre du site
# (message « reauthorize ») : un partage retiré, une session expirée ou un compte désactivé coupent les flux
# (« revoked » : la vue repasse en interrogation HTTP, qui applique les droits du moment).
class PresenceChannel < ApplicationCable::Channel
  periodically :reauthorize!, every: 60.seconds

  def self.stream_for_tenant(site, tenant_id) = "presence:site:#{site.id}:tenant:#{tenant_id}"

  # Flux des visiteurs d'un hôte DANS UNE ENTITÉ : celui de l'hôte lui-même et celui que suit son assistant (NOT-05 ; la
  # délégation ne vaut que dans l'entité où elle est posée, G5 Axionyx du 13/11, MEDIUM). Lié à l'entité pour l'hôte
  # aussi (revue sécurité 7262eba, LOW-1) : un hôte de deux entités ne reçoit jamais, dans la session de l'une, le
  # signal d'un visiteur de l'autre.
  def self.stream_for_host(site, tenant_id, user_id) = "presence:site:#{site.id}:tenant:#{tenant_id}:host:#{user_id}"

  # Après une arrivée ou un départ validé (ArrivalRecorder) : signal sans contenu personnel, à l'entité et à l'hôte.
  def self.changed!(site, tenant, host_user_id: nil)
    ActionCable.server.broadcast(stream_for_tenant(site, tenant.id), { type: "changed" })
    return unless host_user_id

    ActionCable.server.broadcast(stream_for_host(site, tenant.id, host_user_id), { type: "changed" })
  end

  # Partage du registre modifié sur ce site : chaque abonné revérifie ses droits sans attendre.
  def self.reauthorize_site!(site)
    site.site_tenants.each { |st| ActionCable.server.broadcast(stream_for_tenant(site, st.tenant_id), { type: "reauthorize" }) }
  end

  def subscribed
    @site = Site.find_by(public_id: params[:site].to_s)
    return reject unless @site && session_valid?

    @streams = authorized_streams
    return reject if @streams.empty?

    follow(@streams)
  end

  private

  def authorized_streams
    ids = CrossTenant::SiteRegistry.presence_tenant_ids(@site, auth_context)
    return [] if ids.empty?
    unless auth_context.can?(Seuil::Permissions::PRESENCE_READ_ALL)
      tenant_id = auth_context.tenant.id
      return [ current_session.user_id, *auth_context.delegator_ids ].map { |user_id| self.class.stream_for_host(@site, tenant_id, user_id) }
    end

    ids.map { |tenant_id| self.class.stream_for_tenant(@site, tenant_id) }
  end

  def follow(streams)
    streams.each do |name|
      stream_from(name, coder: ActiveSupport::JSON) { |message| message["type"] == "reauthorize" ? reauthorize!(force: false) : transmit(message) }
    end
  end

  # Minuterie et message « reauthorize » peuvent se croiser sur les fils d'Action Cable : un verrou par abonnement
  # rend le calcul et le changement de flux atomiques (G5 de contrôle du PC1) ; une demande reçue moins de
  # REAUTHORIZE_MIN_INTERVAL après la précédente est ignorée (rafale d'un changement de partage), la minuterie
  # rattrape au plus tard 60 s après.
  REAUTHORIZE_MIN_INTERVAL = 2.seconds

  def reauthorize!(force: true)
    return if @site.nil?

    lock = (@reauthorize_lock ||= Mutex.new)
    return unless lock.try_lock

    begin
      return if !force && @reauthorized_at && Time.current - @reauthorized_at < REAUTHORIZE_MIN_INTERVAL

      @reauthorized_at = Time.current
      @auth_context = nil
      current = session_valid? ? authorized_streams : []
      return if current == @streams

      stop_all_streams
      @streams = current
      return transmit({ type: "revoked" }) if current.empty?

      follow(current)
      transmit({ type: "changed" })
    ensure
      lock.unlock
    end
  end
end
