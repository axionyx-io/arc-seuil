# frozen_string_literal: true

module KioskApp
  # Tablette simulée du Studio (V2-17/18, ADR-0031) : /kiosk/design/:token rend le VRAI kiosque de l'entité sur ce site,
  # dans l'iframe du back-office (TabletTwin.vue). Jeton d'aperçu en mode « design » (KioskPreview.issue_design, 10 min) :
  # aucune tablette activée, aucune écriture (BaseController#roll_back_preview_writes).
  #
  # SEULE page encadrable de Seuil : frame-ancestors 'self' (même origine), dérogation acceptée par Axionyx le 02/12 à
  # 17h07 ; toute autre réponse garde frame-ancestors 'none' (spec/requests/kiosk/design_frame_spec.rb).
  class DesignsController < PreviewsController
    allow_preview :show

    def show
      return reject_preview("mismatch") unless preview&.design?

      render_shell
      # Dérogation posée sur CETTE réponse seulement, après vérification du jeton : un refus (404, 410) reste 'none'.
      request.content_security_policy = request.content_security_policy.clone.tap { |policy| policy.frame_ancestors :self }
    end
  end
end
