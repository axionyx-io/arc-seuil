# frozen_string_literal: true

module App
  # Choix de l'entité pour la session (une personne peut tenir des rôles dans plusieurs entités, §4).
  class TenantSelectionsController < BaseController
    skip_before_action :require_tenant!
    skip_after_action :verify_authorized

    def index
      @tenants = CrossTenant::Authentication.tenants_for(current_user)
      redirect_to new_app_session_path, alert: t("app.tenant_selections.none") if @tenants.empty?
    end

    def create
      tenant = CrossTenant::Authentication.tenants_for(current_user).find_by!(public_id: params[:tenant_id])
      select_tenant!(tenant)
      redirect_to app_root_path, notice: t("app.tenant_selections.selected", name: tenant.name)
    end
  end
end
