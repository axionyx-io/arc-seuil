# frozen_string_literal: true

# Alertes de la liste de surveillance (SEC-02) : signal « changed » sans contenu vers les seuls watchlist.manage de
# l'entité de la session ; l'écran relit les alertes par HTTP (lecture journalisée). Droits revérifiés toutes les 60 s.
class WatchlistChannel < ApplicationCable::Channel
  periodically :reauthorize!, every: 60.seconds

  def self.stream_name(tenant) = "watchlist:#{tenant.id}"

  def self.changed!(tenant)
    ActionCable.server.broadcast(stream_name(tenant), { type: "changed" })
  end

  def subscribed
    return reject unless allowed?

    @tenant = current_session.tenant
    stream_from self.class.stream_name(@tenant)
  end

  private

  # Paramètre « tenant » : l'entité de la session, jamais une autre.
  def allowed?
    session_valid? && current_session.tenant.public_id == params[:tenant].to_s &&
      auth_context.can?(Seuil::Permissions::WATCHLIST_MANAGE)
  end

  def reauthorize!
    return if @tenant.nil?

    @auth_context = nil
    return if allowed? && current_session.tenant_id == @tenant.id

    stop_all_streams
    @tenant = nil
    transmit({ type: "revoked" })
  end
end
