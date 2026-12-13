# frozen_string_literal: true

module KioskApp
  # Espace cloisonné de la tablette (SECU-05, ADR-0010) : jeton d'appareil dans un cookie signé
  # HttpOnly limité au chemin /kiosk, aucune session utilisateur, aucun lien vers le back-office.
  #
  # Aperçu (ADM-08) : un jeton KioskPreview (en-tête X-Seuil-Preview) remplace le jeton d'appareil sur les
  # seules actions déclarées par `allow_preview` ; toute autre action le refuse (404 neutre). Pendant un
  # aperçu, la requête s'exécute dans une transaction annulée et aucun job ne part (ApplicationJob) : zéro
  # écriture, même si une action oublie de tester Current.preview?.
  class BaseController < ApplicationController
    DEVICE_COOKIE = :seuil_kiosk_device
    PREVIEW_HEADER = "X-Seuil-Preview"

    layout "kiosk"

    REMOTE_HEADER = "X-Seuil-Remote"

    class_attribute :preview_actions, instance_writer: false, default: [].freeze
    # Enregistrement sans contact (KIO-14) : actions du parcours d'arrivée ouvertes au téléphone du visiteur (en-tête
    # X-Seuil-Remote, session liée à ce téléphone) ; toute autre action le refuse (404 neutre).
    class_attribute :remote_actions, instance_writer: false, default: [].freeze
    # … dont celles qui enregistrent l'arrivée : elles consomment la session (usage unique).
    class_attribute :remote_consuming, instance_writer: false, default: [].freeze

    def self.allow_preview(*actions)
      self.preview_actions = (preview_actions + actions.map(&:to_s)).freeze
    end

    def self.allow_remote(*actions, consumes: [])
      self.remote_actions = (remote_actions + actions.map(&:to_s) + Array(consumes).map(&:to_s)).freeze
      self.remote_consuming = (remote_consuming + Array(consumes).map(&:to_s)).freeze
    end

    # Garde distincte de l'authentification : elle s'applique aussi aux actions qui sautent authenticate_kiosk!
    # (activation), où un jeton d'aperçu ne doit rien ouvrir ni écrire.
    # Aucune réponse du kiosque ne reste dans le cache HTTP de la tablette (noms masqués, jetons, hôtes) après
    # l'effacement des 60 s (KIO-08, relecture PC2) ; seuls les fichiers du thème s'en dispensent.
    before_action :no_store
    before_action :capture_release
    before_action :refuse_preview_outside_allowed_actions
    before_action :refuse_remote_outside_allowed_actions
    before_action :authenticate_kiosk!
    around_action :roll_back_preview_writes
    around_action :claim_remote_session

    helper_method :current_kiosk, :current_site, :preview

    private

    def current_kiosk
      Current.kiosk
    end

    # Point 18 de la V2 : version de la tablette que ce visiteur a vue (identifiant public, 36 caractères au plus) ;
    # KioskPublication.release_for décide si elle est encore acceptée (effective, ou précédente depuis < 30 min).
    def capture_release
      Current.kiosk_release = request.headers[KioskPublication::HEADER].to_s.first(36).presence
    end

    def preview
      Current.preview
    end

    def current_site
      preview ? preview.site : current_kiosk&.site
    end

    # Entités servies par ce kiosque : celles du site, ou la seule entité de l'aperçu.
    def kiosk_tenants
      preview ? [ preview.tenant ] : SiteScope.tenants_for(current_site)
    end

    # Enregistrement sans contact (KIO-14) : c'est un lien vers l'extérieur (le téléphone du visiteur). Coupé dès qu'UNE
    # entité servie par ce kiosque est en installation interne (V2, décision E3 d'Axionyx) : le QR est montré avant le
    # choix de l'entité.
    def remote_allowed?
      kiosk_tenants.all?(&:external_links?)
    end

    def kiosk_tenant_for(public_id)
      kiosk_tenants.find { |tenant| tenant.public_id == public_id.to_s }
    end

    def preview_token
      request.headers[PREVIEW_HEADER].presence
    end

    def remote_token
      request.headers[REMOTE_HEADER].presence
    end

    def authenticate_kiosk!
      return authenticate_preview!(preview_token) if preview_token
      return authenticate_remote!(remote_token) if remote_token

      kiosk = Kiosk.authenticate(cookies.signed[DEVICE_COOKIE])
      if kiosk.nil?
        cookies.delete(DEVICE_COOKIE, path: "/kiosk")
        return kiosk_unauthenticated
      end

      Current.kiosk = kiosk
      kiosk.touch_seen! if kiosk.last_seen_at.nil? || kiosk.last_seen_at < 30.seconds.ago
    end

    # Refus d'une session distante (revue sécurité 8495119, MEDIUM-2) : le jeton vient du client. Jeton inconnu → journal
    # Rails seulement (sans le jeton), JAMAIS l'audit (sa chaîne et son verrou d'ancre servent aussi l'évacuation) ;
    # session existante → audit, une fois par session et par minute au plus.
    REJECTION_AUDIT_EVERY = 1.minute

    def journal_remote_rejection(reason)
      token = remote_token
      session = token && KioskRemoteSession.find_by(token_digest: KioskRemoteSession.digest(token))
      unless session
        Rails.logger.warn({ event: "kiosk.remote_rejected", reason: reason, action: action_name }.to_json)
        return
      end
      return unless Rack::Attack.cache.store.write("kiosk-remote-rejected:#{session.id}", 1, expires_in: REJECTION_AUDIT_EVERY, unless_exist: true)

      Seuil::Audit.record("kiosk.remote_rejected", actor: "kiosk_remote", tenant: nil, after: { "reason" => reason, "action" => action_name })
    end

    def refuse_remote_outside_allowed_actions
      reject_remote("route") if remote_token && !remote_actions.include?(action_name)
    end

    # Téléphone du visiteur (KIO-14) : il agit au nom du kiosque qui a affiché le QR (mêmes règles, mêmes entités).
    def authenticate_remote!(token)
      session = KioskRemoteSession.authenticate!(token, cookies.signed[KioskRemoteSession::PHONE_COOKIE])
      Current.kiosk = session.kiosk
      Current.kiosk_remote = session
      reject_remote("internal") unless remote_allowed? # session ouverte avant le passage en installation interne
    rescue KioskRemoteSession::Rejected => e
      reject_remote(e.reason)
    end

    # page: true pour le lien /visit/kiosk?token=… : toujours 410, comme un lien visiteur inconnu ou expiré (SECU-10, sans
    # oracle sur l'existence du jeton) ; la raison n'est que dans le journal.
    def reject_remote(reason, page: false)
      journal_remote_rejection(reason)
      status = page || %w[expired used].include?(reason) ? :gone : :not_found
      respond_to do |format|
        # Page du lien de la borne : « Rescannez la borne », jamais « demandez à votre hôte ».
        file = status == :gone ? "410-kiosque.html" : "#{Rack::Utils.status_code(status)}.html"
        format.html { render file: Rails.public_path.join(file), status: status, layout: false }
        format.any { render json: { error: status.to_s }, status: status }
      end
    end

    # Arrivée depuis le téléphone (usage unique) : la session est RÉSERVÉE avant l'enregistrement (deux envois simultanés
    # n'en font passer qu'un), rendue si l'arrivée est refusée (formulaire incomplet) OU si l'action lève (revue CDC
    # cdc_tete_96c6040, LOW-1 de cdc_8be527b_kio14 : sans ensure, une erreur consommait la session), consommée sinon ; le
    # cookie du téléphone est alors retiré.
    def claim_remote_session
      session = Current.kiosk_remote
      return yield unless session && remote_consuming.include?(action_name)
      return reject_remote("used") unless session.consume!

      used = false
      begin
        yield
        used = response.successful?
      ensure
        KioskRemoteSession.where(id: session.id).update_all(used_at: nil) unless used # rubocop:disable Rails/SkipsModelValidations
      end
      return unless used

      Seuil::Audit.record("kiosk.remote_used", actor: Current.kiosk, tenant: nil, after: { "kiosk" => Current.kiosk.public_id })
      cookies.delete(KioskRemoteSession::PHONE_COOKIE, path: "/")
    end

    def refuse_preview_outside_allowed_actions
      reject_preview("route") if preview_token && !preview_actions.include?(action_name)
    end

    def authenticate_preview!(token)
      Current.preview = KioskPreview.verify!(token)
    rescue KioskPreview::Rejected => e
      reject_preview(e.reason)
    end

    # Refus neutre (404, ou 410 si le jeton a expiré) ; le motif seul est journalisé, jamais le jeton. Une ligne d'audit
    # par jeton, motif et chemin et par minute au plus (comme REJECTION_AUDIT_EVERY) : une lecture
    # refusée rejouée par le client n'écrit pas une 2e ligne identique ; la 1re est toujours écrite, chaque refus reste
    # dans le journal Rails (sans jeton). Clé de limitation : empreinte HMAC du jeton, jamais le jeton.
    def reject_preview(reason)
      path = request.path.first(60).gsub(%r{/preview/.+}, "/preview/…")
      Rails.logger.info({ event: "kiosk.preview_rejected", reason: reason, path: path }.to_json)
      token = preview_token || params[:token].to_s
      digest = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key("kiosk-preview-rejected"), token)
      if Rack::Attack.cache.store.write("kiosk-preview-rejected:#{digest}:#{reason}:#{path}", 1, expires_in: REJECTION_AUDIT_EVERY, unless_exist: true)
        Seuil::Audit.record("kiosk.preview_rejected", actor: "kiosk_preview", tenant: nil, after: { "reason" => reason, "path" => path })
      end
      status = reason == "expired" ? :gone : :not_found
      respond_to do |format|
        format.html { render file: Rails.public_path.join("#{Rack::Utils.status_code(status)}.html"), status: status, layout: false }
        format.any { render json: { error: status.to_s }, status: status }
      end
    end

    def roll_back_preview_writes
      return yield unless Current.preview?

      ActiveRecord::Base.transaction(requires_new: true) do
        yield
        raise ActiveRecord::Rollback
      end
    end

    def kiosk_unauthenticated
      respond_to do |format|
        format.html { render "kiosk_app/activations/new", status: :unauthorized }
        format.json { render json: { error: "kiosk_unauthenticated" }, status: :unauthorized }
      end
    end

    def write_device_cookie(token)
      cookies.signed[DEVICE_COOKIE] = { value: token, httponly: true, secure: request.ssl?, same_site: :strict,
                                        path: "/kiosk", expires: 2.years.from_now }
    end
  end
end
