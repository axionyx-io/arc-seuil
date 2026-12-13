# frozen_string_literal: true

module App
  module Admin
    # Ouverture de la tablette simulée du Studio (V2-17/18, ADR-0031) : jeton « design » de 10 minutes pour un site de
    # l'entité courante (réglages du site : settings.manage), journalisé (kiosk.design_opened). Site d'une autre entité :
    # 404 neutre.
    class KioskDesignSessionsController < BaseController
      def create
        site = policy_scope(Site).find_by_public_id!(params.expect(:site))
        authorize site, :update?
        token, expires_at = KioskPreview.issue_design(tenant: current_tenant, site: site)
        Seuil::Audit.record("kiosk.design_opened", subject: site, after: { "site" => site.public_id })
        render json: { url: kiosk_design_path(token: token), expires_at: expires_at }, status: :created
      end
    end
  end
end
