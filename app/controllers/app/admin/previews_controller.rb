# frozen_string_literal: true

module App
  module Admin
    # Émission d'un jeton d'aperçu du parcours (ADM-08) pour un site et un type de l'entité courante, valable
    # 10 minutes ; journalisé (kiosk.previewed). Site ou type d'une autre entité : 404 neutre.
    class PreviewsController < BaseController
      def create
        site = policy_scope(Site).find_by_public_id!(params.expect(:site))
        visitor_type = policy_scope(VisitorType).find_by_public_id!(params.expect(:visitor_type))
        authorize site, :show?
        token, expires_at = KioskPreview.issue(tenant: current_tenant, site: site, visitor_type: visitor_type)
        Seuil::Audit.record("kiosk.previewed", subject: visitor_type, after: { "site" => site.public_id, "visitor_type" => visitor_type.key })
        render json: { url: kiosk_preview_path(token: token), expires_at: expires_at }, status: :created
      end
    end
  end
end
