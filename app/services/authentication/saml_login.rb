# frozen_string_literal: true

require "onelogin/ruby-saml"

module Authentication
  # Connexion unique SAML 2.0 d'une entité (INT-09), avec ruby-saml (≥ 1.18, failles de contournement de signature de
  # 2025 corrigées). Liaison HTTP-Redirect pour la demande, HTTP-POST pour la réponse.
  #
  # Garde-fous (mêmes que l'OIDC) :
  # - signature : ASSERTION signée exigée (want_assertions_signed), par le certificat réglé du fournisseur (jamais un
  #   certificat porté par la réponse) ; aucun XML non signé, une seule assertion (pas d'emballage de signature, XSW) ;
  #   RSA-SHA-256 au moins pour la signature et SHA-256 au moins pour les empreintes (SHA-1 refusé, vérifié ici) ;
  # - audience = identifiant SP propre à CE fournisseur (…/app/sso/saml/<fournisseur>) : une assertion émise pour
  #   l'entité d'à côté est refusée ; destination et destinataire = adresse de retour d'Arc Seuil ;
  # - horloge : NotBefore / NotOnOrAfter des conditions et de la confirmation, tolérance 60 s ;
  # - rejeu : la réponse doit répondre à NOTRE demande (InResponseTo = identifiant gardé dans la session chiffrée du
  #   navigateur, à usage unique, 10 min) ; une réponse non sollicitée (IdP-initiated) est refusée ; RelayState = state ;
  # - identité, domaine prouvé, rôles par « saml:<groupe> » de l'entité du fournisseur : Authentication::SsoProjection.
  class SamlLogin
    include Outcomes

    PENDING_TTL = OidcLogin::PENDING_TTL
    CLOCK_DRIFT = 60
    MAX_RESPONSE_BYTES = 256 * 1024
    # Entra ID remplace la liste des groupes par ce lien au-delà de 150 groupes.
    GROUPS_OVERAGE = "http://schemas.microsoft.com/claims/groups.link"
    # Algorithmes acceptés sur les signatures de la réponse (ruby-saml accepte encore SHA-1 en lecture) : jamais SHA-1.
    SIGNATURE_ALGORITHMS = [ XMLSecurity::Document::RSA_SHA256, XMLSecurity::Document::RSA_SHA384, XMLSecurity::Document::RSA_SHA512 ].freeze
    DIGEST_ALGORITHMS = [ XMLSecurity::Document::SHA256, XMLSecurity::Document::SHA384, XMLSecurity::Document::SHA512 ].freeze
    DSIG = { "ds" => "http://www.w3.org/2000/09/xmldsig#" }.freeze
    # NameID changeant à chaque connexion : jamais une identité stable (revue sécurité 0ddf6fc, LOW-3).
    TRANSIENT = "urn:oasis:names:tc:SAML:2.0:nameid-format:transient"
    NAME_KEYS = %w[http://schemas.microsoft.com/identity/claims/displayname displayName name].freeze
    EMAIL_KEYS = %w[http://schemas.xmlsoap.org/ws/2005/05/identity/claims/emailaddress email mail].freeze

    def initialize(acs_url:, entity_base:, ip: nil, user_agent: nil)
      @acs_url = acs_url
      @entity_base = entity_base
      @ip = ip
      @user_agent = user_agent
    end

    # Identifiant SP (audience) d'un fournisseur.
    def self.sp_entity_id(entity_base, provider) = "#{entity_base}/#{provider.public_id}"

    def start(provider, email)
      ActsAsTenant.with_tenant(provider.tenant) do
        state = SecureRandom.urlsafe_base64(32)
        request = OneLogin::RubySaml::Authrequest.new
        url = request.create(settings(provider), "RelayState" => state)
        OidcLogin::Start.new(url: url, pending: { "k" => "saml", "p" => provider.public_id, "s" => state, "r" => request.uuid,
                                                  "until" => PENDING_TTL.from_now.to_i }, reason: nil)
      end
    rescue OneLogin::RubySaml::SettingError
      fail!(email.presence || "sso", :sso_unavailable)
      OidcLogin::Start.new(url: nil, pending: nil, reason: :sso_unavailable)
    end

    def finish(pending, saml_response:, relay_state:)
      return fail!("sso", :sso_expired) unless pending.is_a?(Hash) && pending["k"] == "saml" && pending["until"].to_i >= Time.current.to_i
      return fail!("sso", :sso_state) unless relay_state.is_a?(String) && pending["s"].is_a?(String) &&
                                           ActiveSupport::SecurityUtils.secure_compare(relay_state, pending["s"])

      provider = CrossTenant::SsoProviders.find_enabled(pending["p"])
      return fail!("sso", :sso_unknown_domain) unless provider&.saml?

      ActsAsTenant.with_tenant(provider.tenant) { complete(provider, pending, saml_response) }
    end

    def settings(provider)
      OneLogin::RubySaml::Settings.new.tap do |s|
        s.sp_entity_id = self.class.sp_entity_id(@entity_base, provider)
        s.assertion_consumer_service_url = @acs_url
        s.assertion_consumer_service_binding = "urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST"
        s.idp_entity_id = provider.saml_idp_entity_id
        s.idp_sso_service_url = provider.saml_idp_sso_url
        s.idp_sso_service_binding = "urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect"
        s.idp_cert = provider.saml_idp_certificate
        s.soft = true
        s.security[:want_assertions_signed] = true
        s.security[:strict_audience_validation] = true
        s.security[:digest_method] = XMLSecurity::Document::SHA256
        s.security[:signature_method] = XMLSecurity::Document::RSA_SHA256
      end
    end

    private

    def complete(provider, pending, saml_response)
      return fail!("sso", :sso_denied) unless saml_response.is_a?(String) && saml_response.present? && saml_response.bytesize <= MAX_RESPONSE_BYTES

      response = OneLogin::RubySaml::Response.new(saml_response, settings: settings(provider), matches_request_id: pending["r"],
                                                                 allowed_clock_drift: CLOCK_DRIFT)
      return fail!("sso", :sso_assertion_invalid) unless strong_algorithms?(response.document)
      return invalid!(response) unless response.is_valid? && response.in_response_to == pending["r"] && response.assertion_id.present?

      attributes = response.attributes
      login = attributes[provider.saml_login_key].presence || response.nameid
      return fail!(login.to_s.first(128).presence || "sso", :sso_subject) if response.name_id_format == TRANSIENT
      return fail!(login.to_s.first(128).presence || "sso", :sso_groups_overage) if attributes[GROUPS_OVERAGE].present?

      SsoProjection.new(ip: @ip, user_agent: @user_agent)
                   .call(provider, login: login, subject: response.nameid, groups: attributes.multi(provider.saml_groups_key),
                                   name: NAME_KEYS.lazy.filter_map { |key| attributes[key].presence }.first,
                                   email: EMAIL_KEYS.lazy.filter_map { |key| attributes[key].presence }.first)
    rescue OneLogin::RubySaml::ValidationError, REXML::ParseException, ArgumentError
      fail!("sso", :sso_assertion_invalid)
    end

    # Toute signature de la réponse (réponse et assertion) en RSA-SHA-256+ avec empreintes SHA-256+ ; au moins une.
    # Les assertions chiffrées ne sont pas acceptées (aucune clé SP) : le document reçu est celui qui est vérifié ; si
    # elles l'étaient un jour, contrôler aussi response.decrypted_document (revue 689f1b0).
    def strong_algorithms?(document)
      methods = REXML::XPath.match(document, "//ds:SignatureMethod", DSIG).map { |node| node.attributes["Algorithm"] }
      digests = REXML::XPath.match(document, "//ds:DigestMethod", DSIG).map { |node| node.attributes["Algorithm"] }
      methods.any? && digests.any? && (methods - SIGNATURE_ALGORITHMS).empty? && (digests - DIGEST_ALGORITHMS).empty?
    end

    # Journal sans donnée personnelle : nombre d'erreurs de validation seulement (leur texte cite parfois des valeurs).
    def invalid!(response)
      Rails.logger.warn({ event: "sso.saml_invalid", errors: response.errors.size }.to_json)
      fail!("sso", :sso_assertion_invalid)
    end
  end
end
