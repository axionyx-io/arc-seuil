# frozen_string_literal: true

module App
  # Connexion unique OIDC ou SAML 2.0 (INT-09). Départ : l'utilisateur tape son adresse professionnelle et choisit
  # « Continuer avec la connexion unique » ; jamais de redirection automatique vers le fournisseur, le formulaire du compte
  # de secours reste sur la même page (R1). La demande en cours (state, nonce et vérificateur PKCE, ou identifiant de la
  # demande SAML) vit dans la session chiffrée du navigateur, et en est effacée AVANT toute vérification (usage unique :
  # un retour rejoué est refusé).
  #
  # Retour SAML (HTTP-POST venu du fournisseur, donc d'un autre site) : le cookie de session SameSite=Lax n'y est pas
  # envoyé. `saml_acs` ne vérifie RIEN, n'ouvre rien et ne réécrit pas le cookie de session : il renvoie la réponse,
  # telle quelle, à `saml_finish` par un formulaire de la page d'Arc Seuil (envoi automatique par /app-sso-continue.js,
  # bouton sinon) ; cette requête-là, émise par le site lui-même, porte la session : la réponse y est vérifiée contre la
  # demande gardée en session.
  # Protection contre la falsification de `saml_finish` (G5 INT-09, LOW-1) : le jeton CSRF de Rails est impossible ici
  # (la page de relais est rendue sans la session du navigateur) ; à sa place, (1) le formulaire porte un jeton signé,
  # valable 2 minutes, lié à CETTE réponse et à ce RelayState ; (2) l'en-tête Origin doit être l'adresse configurée de
  # l'application ; (3) la réponse doit répondre à la demande gardée dans la session (InResponseTo, RelayState).
  class SsoController < BaseController
    PENDING_KEY = :sso_pending
    RELAY_TTL = 2.minutes

    skip_before_action :authenticate_user!, :require_tenant!
    skip_after_action :verify_authorized
    # Réponse SAML postée par le fournisseur (aucun jeton CSRF possible), puis relayée : jeton de relais signé, Origin et
    # demande de la session à la place du jeton de Rails (voir l'en-tête).
    skip_forgery_protection only: %i[saml_acs saml_finish]

    def create
      return login_page(:sso_unavailable) if sso_base.nil? # adresse de l'application non configurée (production)

      email = params[:email].to_s
      provider = Authentication::OidcLogin.provider_for(email)
      result = provider&.saml? ? saml_login.start(provider, email) : oidc_login.start(email, provider)
      if result.redirect?
        session[PENDING_KEY] = result.pending
        redirect_to_provider(result.url)
      else
        login_page(result.reason)
      end
    end

    def callback
      return login_page(:sso_unavailable) if sso_base.nil?

      pending = session.delete(PENDING_KEY)
      finish_with(oidc_login.finish(pending, { state: params[:state], code: params[:code], error: params[:error] }))
    end

    def saml_acs
      @saml_response = params[:SAMLResponse].to_s
      @relay_state = params[:RelayState].to_s
      return head(:unprocessable_content) if @saml_response.empty? || @saml_response.bytesize > Authentication::SamlLogin::MAX_RESPONSE_BYTES

      request.session_options[:skip] = true
      @relay_token = relay_verifier.generate({ "h" => relay_digest(@saml_response, @relay_state) }, purpose: :saml_relay, expires_in: RELAY_TTL)
      response.headers["Cache-Control"] = "no-store"
      render :saml_continue, layout: "app"
    end

    def saml_finish
      return login_page(:sso_unavailable) if sso_base.nil?
      return login_page(:sso_state) unless same_origin? && relay_token_valid?

      pending = session.delete(PENDING_KEY)
      finish_with(saml_login.finish(pending, saml_response: params[:SAMLResponse], relay_state: params[:RelayState]))
    end

    private

    # Départ vers le fournisseur : jamais une redirection 302 en réponse au formulaire, que la CSP du back-office
    # (form-action 'self') bloquerait dans le navigateur (elle couvre aussi les redirections d'un envoi de formulaire) ;
    # une page de l'application navigue vers le fournisseur (/app-sso-continue.js, lien si le script ne tourne pas).
    def redirect_to_provider(url)
      @provider_url = url
      response.headers["Cache-Control"] = "no-store"
      response.headers["Referrer-Policy"] = "no-referrer"
      render :redirect, layout: "app"
    end

    def finish_with(result)
      return login_page(result.reason) unless result.success?

      Rack::Attack.reset_sso_counters!(email: result.user.login, ip: request.remote_ip)
      reset_session
      write_session_cookie(result.token)
      redirect_to app_root_path, notice: t("app.sessions.welcome", name: result.user.name)
    end

    def login_page(reason)
      # Fournisseur en panne : un seul message, celui qui renvoie au compte de secours (R1).
      @sso_unavailable = reason == :sso_unavailable
      flash.now[:alert] = t("app.sessions.failures.#{reason}", default: t("app.sessions.failures.sso_failed")) unless @sso_unavailable
      render "app/sessions/new", status: :unprocessable_content
    end

    def sso_base = Authentication::SsoUrls.base(request)

    def relay_verifier = Rails.application.message_verifier(:saml_relay)

    def relay_digest(saml_response, relay_state) = Digest::SHA256.hexdigest("#{saml_response}\n#{relay_state}")

    def relay_token_valid?
      data = relay_verifier.verified(params[:relay_token].to_s, purpose: :saml_relay)
      data.is_a?(Hash) && data["h"].is_a?(String) &&
        ActiveSupport::SecurityUtils.secure_compare(data["h"], relay_digest(params[:SAMLResponse].to_s, params[:RelayState].to_s))
    end

    # Requête émise par une page de l'application elle-même (le navigateur pose Origin sur tout POST).
    def same_origin?
      origin = request.headers["Origin"].to_s
      origin.present? && origin == URI(sso_base).then { |u| "#{u.scheme}://#{u.host}#{":#{u.port}" unless u.port == u.default_port}" }
    end

    def oidc_login
      Authentication::OidcLogin.new(redirect_uri: Authentication::SsoUrls.oidc_redirect_uri(sso_base), ip: request.remote_ip,
                                    user_agent: request.user_agent)
    end

    def saml_login
      Authentication::SamlLogin.new(acs_url: Authentication::SsoUrls.saml_acs_url(sso_base),
                                    entity_base: Authentication::SsoUrls.saml_entity_base(sso_base),
                                    ip: request.remote_ip, user_agent: request.user_agent)
    end
  end
end
