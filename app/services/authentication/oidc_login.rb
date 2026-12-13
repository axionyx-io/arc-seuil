# frozen_string_literal: true

module Authentication
  # Connexion unique OIDC d'une entité (INT-09), en deux temps :
  #   start(email)          → domaine PROUVÉ d'un fournisseur activé → adresse d'autorisation (code + PKCE S256, state,
  #                           nonce) et données de la demande à garder dans la session chiffrée du navigateur (10 min) ;
  #   finish(pending, params) → state vérifié (temps constant) puis effacé par l'appelant (usage unique), code échangé,
  #                           jeton d'identité vérifié (Oidc::IdToken), compte et rôles projetés, session ouverte.
  #
  # Garde-fous :
  # - identité = (fournisseur, émetteur, sujet) ; jamais de rattachement par login à un compte d'annuaire ou local ; un
  #   login déjà porté par un autre compte → refus (sso_account_conflict), sans rien modifier ;
  # - le login (preferred_username, sinon email) doit être dans un domaine PROUVÉ du fournisseur : une entité ne crée
  #   jamais un compte au nom d'un domaine d'une autre ;
  # - rôles déduits des groupes du jeton, dans l'entité du fournisseur SEULEMENT, par ses correspondances
  #   « oidc:<groupe> » (même modèle anti-élévation que les groupes AD : une correspondance ne donne que des
  #   permissions que son auteur détient) ; un groupe d'une autre entité ne donne rien ; aucun rôle → refus ;
  # - fournisseur en panne ou circuit ouvert → « Le fournisseur de connexion ne répond pas, utilisez le compte de secours », jamais un
  #   autre repli d'authentification (R1) ; une session ouverte n'est jamais revalidée en ligne (R2).
  class OidcLogin
    include Outcomes

    PENDING_TTL = 10.minutes
    EMAIL = SsoProjection::EMAIL
    UNAVAILABLE = Seuil::Adapters::Directory::Base::Unavailable

    Start = Data.define(:url, :pending, :reason) do
      def redirect? = url.present?
    end

    def initialize(redirect_uri:, ip: nil, user_agent: nil)
      @redirect_uri = redirect_uri
      @ip = ip
      @user_agent = user_agent
    end

    # Fournisseur activé du domaine PROUVÉ de l'adresse (toutes entités), ou nil.
    def self.provider_for(email)
      email = email.to_s.strip.downcase
      CrossTenant::SsoProviders.for_email(email) if email.match?(EMAIL)
    end

    def start(email, provider = self.class.provider_for(email))
      email = email.to_s.strip.downcase
      return start_failure(email, :sso_unknown_domain) unless provider&.oidc?

      ActsAsTenant.with_tenant(provider.tenant) do
        adapter = Seuil::Adapters::Directory::Oidc.new(provider)
        return start_failure(email, :sso_unavailable) if adapter.circuit_open?

        adapter.ensure_metadata!
        verifier = SecureRandom.urlsafe_base64(48)
        pending = { "p" => provider.public_id, "s" => SecureRandom.urlsafe_base64(32), "n" => SecureRandom.urlsafe_base64(32),
                    "v" => verifier, "until" => PENDING_TTL.from_now.to_i }
        challenge = Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)
        url = adapter.authorization_url(state: pending["s"], nonce: pending["n"], code_challenge: challenge,
                                        redirect_uri: @redirect_uri, login_hint: email)
        Start.new(url: url, pending: pending, reason: nil)
      end
    rescue UNAVAILABLE
      start_failure(email, :sso_unavailable)
    end

    def finish(pending, params)
      return fail!("sso", :sso_expired) unless pending.is_a?(Hash) && pending["until"].to_i >= Time.current.to_i
      return fail!("sso", :sso_state) unless params[:state].is_a?(String) && pending["s"].is_a?(String) &&
                                           ActiveSupport::SecurityUtils.secure_compare(params[:state], pending["s"])

      provider = CrossTenant::SsoProviders.find_enabled(pending["p"])
      return fail!("sso", :sso_unknown_domain) unless provider&.oidc?

      ActsAsTenant.with_tenant(provider.tenant) { complete(provider, pending, params) }
    end

    private

    def start_failure(email, reason)
      fail!(email.presence, reason)
      Start.new(url: nil, pending: nil, reason: reason)
    end

    def complete(provider, pending, params)
      return fail!("sso", :sso_denied) if params[:error].present? || !params[:code].is_a?(String) || params[:code].length > 4096

      adapter = Seuil::Adapters::Directory::Oidc.new(provider)
      id_token = adapter.exchange_code(code: params[:code], verifier: pending["v"], redirect_uri: @redirect_uri)
      claims = adapter.verify_id_token(id_token, nonce: pending["n"])
      project(provider, claims)
    rescue Oidc::IdToken::Invalid => e
      fail!("sso", :"sso_token_#{e.reason}")
    rescue Seuil::Adapters::Directory::Oidc::Rejected
      fail!("sso", :sso_rejected)
    rescue UNAVAILABLE
      fail!("sso", :sso_unavailable)
    end

    def project(provider, claims)
      if claims["_claim_names"].is_a?(Hash) && claims["_claim_names"].key?(provider.groups_claim)
        return fail!(claims["preferred_username"].to_s.first(128).presence || "sso", :sso_groups_overage)
      end

      SsoProjection.new(ip: @ip, user_agent: @user_agent)
                   .call(provider, login: claims["preferred_username"].presence || claims["email"], subject: claims["sub"],
                                   name: claims["name"], email: claims["email"], groups: claims[provider.groups_claim])
    end
  end
end
