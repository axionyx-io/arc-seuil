# frozen_string_literal: true

# Métadonnées des fournisseurs OIDC (INT-09, résilience R1) : document de découverte et JWKS relus en tâche de fond, toutes
# les 6 heures (config/recurring.yml) et après un réglage. Un échec garde la dernière version valable : une panne du
# fournisseur n'efface jamais ce qu'il faut pour vérifier un jeton dès son retour. Job global ; les lectures hors portée
# passent par CrossTenant::SsoProviders.
class OidcMetadataRefreshJob < ApplicationJob
  tenant_optional!
  queue_as :default

  def perform(provider_public_id = nil)
    providers = provider_public_id ? [ CrossTenant::SsoProviders.find(provider_public_id) ].compact : CrossTenant::SsoProviders.all_enabled
    providers.each do |provider|
      ActsAsTenant.with_tenant(provider.tenant) { Seuil::Adapters::Directory::Oidc.new(provider).refresh_metadata! }
    rescue Seuil::Adapters::Directory::Base::Unavailable => e
      Rails.logger.warn({ event: "sso.metadata_failed", provider: provider.public_id, error: e.message.first(80) }.to_json)
    end
  end
end
