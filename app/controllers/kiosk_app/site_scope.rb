# frozen_string_literal: true

module KioskApp
  # Lectures du kiosque AVANT que le visiteur ait choisi son entité (accueil partagé, KIO-01) :
  # le kiosque ne connaît que son site ; les entités rattachées (site_tenants, tenants) sont des
  # tables globales. Toute lecture scopée ultérieure passe par `with_tenant_of_site`, qui refuse une
  # entité non rattachée au site de la tablette (SECU-05). Fichier autorisé par le cop
  # Seuil/NoWithoutTenant pour les besoins des lots 1 et 2 (recherche des visiteurs attendus du jour).
  module SiteScope
    module_function

    def tenants_for(site)
      site.site_tenants.includes(:tenant).order(primary: :desc).map(&:tenant).select(&:active)
    end

    def tenant_for(site, public_id)
      tenants_for(site).find { |t| t.public_id == public_id.to_s }
    end

    def with_tenant_of_site(site, public_id, &)
      tenant = tenant_for(site, public_id)
      raise ActiveRecord::RecordNotFound, "entité inconnue pour ce site" if tenant.nil?

      ActsAsTenant.with_tenant(tenant, &)
    end
  end
end
