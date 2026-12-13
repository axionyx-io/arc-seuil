# frozen_string_literal: true

module App
  module Admin
    # Fournisseur OIDC de l'entité (INT-09) : émetteur, client, secret (écriture seule, jamais renvoyé), groupe de
    # revendication, activation ; domaines prouvés ; état des métadonnées (dernière lecture, dernier échec) et du
    # coupe-circuit ; adresse de retour à déclarer chez le fournisseur. Chaque changement est journalisé, sans le secret,
    # et annoncé par e-mail aux autres administrateurs de l'entité (SsoChangeAlert, quatre yeux a posteriori).
    class SsoProvidersController < BaseController
      FIELDS = %w[protocol enabled issuer client_id groups_claim saml_idp_entity_id saml_idp_sso_url saml_groups_attribute saml_login_attribute].freeze

      def show
        authorize SsoProvider, :show?
        render json: provider_json(SsoProvider.find_by(tenant: current_tenant))
      end

      def update
        authorize SsoProvider, :update?
        provider = SsoProvider.find_or_initialize_by(tenant: current_tenant)
        before = provider.persisted? ? provider.attributes.slice(*FIELDS) : {}
        attributes = provider_params
        attributes.delete(:client_secret) if attributes[:client_secret].blank?
        provider.assign_attributes(attributes)
        secret_changed = provider.client_secret_changed?
        certificate_changed = provider.saml_idp_certificate_changed?
        provider.save!
        Seuil::Audit.record("sso.configured", subject: provider, before: before,
                                              after: provider.attributes.slice(*FIELDS).merge("secret_changed" => secret_changed,
                                                                                               "certificate_changed" => certificate_changed))
        # Un enregistrement sans changement (même réglage renvoyé) ne déclenche pas d'alerte (revue de f7e1e95).
        SsoChangeAlert.deliver("configured") if before != provider.attributes.slice(*FIELDS) || secret_changed || certificate_changed
        refresh_in_background(provider)
        render json: provider_json(provider)
      end

      # Relecture des clés en tâche de fond (jamais d'appel au fournisseur dans la requête) ; l'écran relit l'état.
      def refresh
        authorize SsoProvider, :refresh?
        provider = SsoProvider.find_by!(tenant: current_tenant)
        OidcMetadataRefreshJob.perform_later(provider.public_id)
        render json: provider_json(provider), status: :accepted
      end

      # Retirer le fournisseur ferme aussi les sessions ouvertes par lui : ses comptes ne se connectent plus.
      def destroy
        authorize SsoProvider, :destroy?
        provider = SsoProvider.find_by!(tenant: current_tenant)
        users = User.where(id: provider.identities.select(:user_id)).to_a
        Seuil::Audit.record("sso.removed", subject: provider, before: provider.attributes.slice(*FIELDS))
        provider.destroy!
        SsoChangeAlert.deliver("removed")
        users.each do |user|
          Session.where(user: user).find_each do |session|
            session.disconnect_cable!
            session.destroy
          end
        end
        head :no_content
      end

      private

      def provider_params
        params.expect(sso_provider: %i[protocol enabled issuer client_id client_secret groups_claim saml_idp_entity_id saml_idp_sso_url
                                       saml_idp_certificate saml_groups_attribute saml_login_attribute])
      end

      def refresh_in_background(provider)
        OidcMetadataRefreshJob.perform_later(provider.public_id) if provider.oidc? && !provider.metadata?
      end

      def provider_json(provider)
        url = Authentication::SsoUrls.base(request)
        base = { can_manage: policy(SsoProvider).manage?, app_url_configured: url.present?,
                 redirect_uri: url && Authentication::SsoUrls.oidc_redirect_uri(url), saml_acs_url: url && Authentication::SsoUrls.saml_acs_url(url),
                 groups_claims: SsoProvider::GROUPS_CLAIMS, protocols: SsoProvider::PROTOCOLS,
                 saml_defaults: { groups_attribute: SsoProvider::SAML_GROUPS_DEFAULT, login_attribute: SsoProvider::SAML_LOGIN_DEFAULT } }
        return base.merge(provider: nil) unless provider

        adapter = Seuil::Adapters::Directory::Oidc.new(provider)
        base.merge(provider: {
          id: provider.public_id, protocol: provider.protocol, enabled: provider.enabled, issuer: provider.issuer, client_id: provider.client_id,
          saml_sp_entity_id: url && Authentication::SamlLogin.sp_entity_id(Authentication::SsoUrls.saml_entity_base(url), provider),
          saml_idp_entity_id: provider.saml_idp_entity_id, saml_idp_sso_url: provider.saml_idp_sso_url,
          saml_certificate: certificate_json(provider), saml_groups_attribute: provider.saml_groups_attribute,
          saml_login_attribute: provider.saml_login_attribute,
          groups_claim: provider.groups_claim, secret_set: provider.client_secret.present?,
          metadata_fetched_at: provider.metadata_fetched_at&.iso8601, metadata_failed_at: provider.metadata_failed_at&.iso8601,
          metadata_error: provider.metadata_error, circuit_open: provider.oidc? && adapter.circuit_open?, mode: adapter.mode,
          domains: provider.domains.order(:domain).map { |domain| domain_json(domain) }
        })
      end

      # Certificat public du fournisseur SAML : empreinte et échéance seulement (le PEM reste dans le réglage).
      def certificate_json(provider)
        cert = provider.saml? && provider.saml_certificate
        return nil unless cert

        { sha256: OpenSSL::Digest::SHA256.hexdigest(cert.to_der).scan(/../).join(":"), not_after: cert.not_after.iso8601 }
      end

      def domain_json(domain)
        { id: domain.public_id, domain: domain.domain, verified_at: domain.verified_at&.iso8601, verified_by: domain.verified_by,
          txt_name: domain.txt_name, txt_value: domain.challenge }
      end
    end
  end
end
