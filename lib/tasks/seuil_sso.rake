# frozen_string_literal: true

# Connexion unique OIDC (INT-09) : preuve d'un domaine par l'opérateur du serveur, pour un intranet sans DNS public
# (l'enregistrement TXT `_arc-seuil.<domaine>` ne peut pas y être lu). L'opérateur est la confiance de l'installation :
# il vérifie hors ligne que l'entité possède bien le domaine. Journalisé dans la chaîne de l'entité (acteur « console »).
namespace :seuil do
  namespace :sso do
    desc "Prouve un domaine de connexion unique : seuil:sso:verify_domain[slug,domaine]"
    task :verify_domain, [ :slug, :domain ] => :environment do |_t, args|
      tenant = Tenant.find_by(slug: args[:slug].to_s) or abort "Entité inconnue : #{args[:slug].inspect}"
      ActsAsTenant.with_tenant(tenant) do
        domain = SsoDomain.find_by(domain: args[:domain].to_s.strip.downcase.delete_suffix(".")) or
          abort "Domaine #{args[:domain].inspect} absent : ajoutez-le d'abord dans l'écran Rôles de l'entité."
        abort "Déjà prouvé le #{domain.verified_at.to_date}." if domain.verified?

        domain.verify!(by: "operator", actor: "console")
        puts "Domaine #{domain.domain} prouvé pour #{tenant.name}."
      end
    end
  end
end
