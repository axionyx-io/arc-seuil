# frozen_string_literal: true

# Compte de passerelle SMS propre à une entité (INT-12, CDC §3.2 l. 126), depuis la ligne de commande du serveur : sans
# lui, l'entité envoie par le compte de la plateforme (SMS_GATEWAY_*, celui d'Axionyx en Cloud). Le jeton est lu dans
# l'environnement (jamais en argument : il resterait dans l'historique du shell) et n'est jamais affiché ni journalisé.
#   SMS_TENANT_ACCOUNT=AC… SMS_TENANT_TOKEN=… SMS_TENANT_SENDER=+41… bin/rails "seuil:sms:credentials[acme]"
#   bin/rails "seuil:sms:clear_credentials[acme]"   (retour au compte de la plateforme)
namespace :seuil do
  namespace :sms do
    find_tenant = lambda do |slug|
      abort "Entité inconnue : #{slug.inspect} (slugs : #{Tenant.order(:slug).pluck(:slug).join(', ')})" unless (tenant = Tenant.find_by(slug: slug.to_s))
      tenant
    end
    change = lambda do |tenant, credentials|
      ActsAsTenant.with_tenant(tenant) do
        tenant.update!(sms_gateway_credentials: credentials)
        Seuil::Audit.record("tenant.sms_credentials_changed", actor: "console", subject: tenant,
                                                              after: { "account" => credentials ? "tenant" : "platform" })
      end
    end

    desc "Pose le compte de passerelle SMS d'une entité (SMS_TENANT_ACCOUNT, SMS_TENANT_TOKEN, SMS_TENANT_SENDER)"
    task :credentials, [ :slug ] => :environment do |_t, args|
      tenant = find_tenant.call(args[:slug])
      credentials = { "account" => ENV["SMS_TENANT_ACCOUNT"], "token" => ENV["SMS_TENANT_TOKEN"], "sender" => ENV["SMS_TENANT_SENDER"] }
                    .transform_values { |v| v.to_s.strip }.compact_blank
      change.call(tenant, credentials)
      puts "#{tenant.name} envoie désormais ses SMS par son propre compte (expéditeur #{credentials['sender']})."
    rescue ActiveRecord::RecordInvalid
      abort "Compte refusé : jeton et expéditeur obligatoires (et le compte, pour une authentification par compte), une ligne chacun."
    end

    desc "Retire le compte propre d'une entité : retour au compte de la plateforme"
    task :clear_credentials, [ :slug ] => :environment do |_t, args|
      tenant = find_tenant.call(args[:slug])
      change.call(tenant, nil)
      puts "#{tenant.name} envoie de nouveau ses SMS par le compte de la plateforme."
    end
  end
end
