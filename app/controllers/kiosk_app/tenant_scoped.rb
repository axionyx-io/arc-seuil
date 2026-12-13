# frozen_string_literal: true

module KioskApp
  # Actions du kiosque pour l'entité choisie à l'écran (KIO-01) : `params[:tenant]` doit désigner une entité
  # servie par ce kiosque (son site, ou l'entité de l'aperçu), sinon 404 neutre ; l'action s'exécute sous sa
  # portée, jamais sur tout le site (docs/developpement.md, règle 1).
  module TenantScoped
    extend ActiveSupport::Concern

    included do
      around_action :within_chosen_tenant
    end

    private

    def chosen_tenant
      @chosen_tenant
    end

    def chosen_site_tenant
      current_site.site_tenants.find { |st| st.tenant_id == chosen_tenant.id }
    end

    # Mode « visiteurs attendus uniquement » (KIO-13) : refus neutre de ce qui ne sert qu'aux visiteurs sans rendez-vous.
    # L'aperçu de l'administrateur (ADM-08) n'écrit rien et reste ouvert.
    def refuse_unannounced_if_expected_only
      return if preview || !chosen_site_tenant&.site_settings&.expected_only

      render json: { error: "expected_only" }, status: :forbidden
    end

    def within_chosen_tenant(&)
      @chosen_tenant = kiosk_tenant_for(params[:tenant]) or raise ActiveRecord::RecordNotFound
      ActsAsTenant.with_tenant(@chosen_tenant, &)
    end
  end
end
