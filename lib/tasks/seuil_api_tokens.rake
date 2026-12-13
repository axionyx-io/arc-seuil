# frozen_string_literal: true

# Jetons de l'API publique (INT-08, ADR-0020) depuis la ligne de commande du serveur, pour l'administrateur qui
# raccorde l'intranet ou un autre outil (docs/api.md) : émission (le jeton en clair n'est affiché qu'une fois, seule
# son empreinte est gardée), liste et révocation par nom. Chaque émission et révocation est journalisée dans la chaîne
# de l'entité, avec l'acteur « console ».
namespace :seuil do
  namespace :api_tokens do
    find_tenant = lambda do |slug|
      abort "Entité inconnue : #{slug.inspect} (slugs : #{Tenant.order(:slug).pluck(:slug).join(', ')})" unless (tenant = Tenant.find_by(slug: slug.to_s))
      tenant
    end

    desc "Émet un jeton : seuil:api_tokens:issue[slug,nom,read|read+write,AAAA-MM-JJ] (expiration facultative)"
    task :issue, [ :slug, :name, :scopes, :expires_on ] => :environment do |_t, args|
      tenant = find_tenant.call(args[:slug])
      abort "usage : bin/rails \"seuil:api_tokens:issue[acme,Intranet,read]\"" if args[:name].blank?

      scopes = args[:scopes].presence&.split("+") || %w[read]
      expires_at = args[:expires_on].presence && Time.zone.parse("#{args[:expires_on]} 23:59:59")
      ActsAsTenant.with_tenant(tenant) do
        record, token = ApiToken.issue!(tenant: tenant, name: args[:name], scopes: scopes, expires_at: expires_at)
        Seuil::Audit.record("api_token.issued", actor: "console", subject: record, after: { "name" => record.name, "scopes" => record.scopes })
        puts "Jeton « #{record.name} » (#{tenant.name}, #{record.scopes.join('+')}#{", expire le #{args[:expires_on]}" if expires_at})."
        puts "Conservez-le dans le coffre de l'outil appelant ; il ne sera plus affiché :"
        puts "  #{token}"
      end
    rescue ActiveRecord::RecordInvalid => e
      abort "Jeton refusé : #{e.record.errors.full_messages.join(', ')}"
    end

    desc "Liste les jetons d'une entité (jamais le jeton lui-même) : seuil:api_tokens:list[slug]"
    task :list, [ :slug ] => :environment do |_t, args|
      tenant = find_tenant.call(args[:slug])
      ActsAsTenant.with_tenant(tenant) do
        ApiToken.order(:name).each do |token|
          state = token.revoked_at ? "révoqué" : (token.usable? ? "actif" : "expiré")
          puts format("%-30s %-11s %-8s utilisé : %s", token.name, token.scopes.join("+"), state, token.last_used_at&.iso8601 || "jamais")
        end
      end
    end

    desc "Révoque un jeton par son nom : seuil:api_tokens:revoke[slug,nom]"
    task :revoke, [ :slug, :name ] => :environment do |_t, args|
      tenant = find_tenant.call(args[:slug])
      ActsAsTenant.with_tenant(tenant) do
        record = ApiToken.find_by(name: args[:name].to_s) || abort("Aucun jeton « #{args[:name]} » dans #{tenant.name}")
        record.revoke!
        Seuil::Audit.record("api_token.revoked", actor: "console", subject: record, before: { "name" => record.name })
        puts "Jeton « #{record.name} » révoqué."
      end
    end
  end
end
