# frozen_string_literal: true

module KioskApp
  # Ouverture d'un aperçu du parcours (ADM-08) : /kiosk/preview/:token rend la coquille du kiosque pour
  # l'entité, le site et le type du jeton, sans tablette activée. Le jeton est ensuite renvoyé par l'application
  # Vue en en-tête X-Seuil-Preview ; aucune écriture n'est possible (BaseController).
  class PreviewsController < HomeController
    allow_preview :show

    def show
      # Un jeton de la tablette simulée n'ouvre pas la page d'aperçu (contrôle de code m9) : chaque page a sa clé.
      return reject_preview("mismatch") if preview&.design?

      render_shell
    end

    private

    # L'URL porte le jeton : il ne doit fuiter ni par l'en-tête Referer ni dans un cache partagé (PC1).
    def render_shell
      response.headers["Referrer-Policy"] = "no-referrer"
      response.headers["Cache-Control"] = "no-store"
      @context = state_payload.merge(preview: state_payload[:preview].merge(token: params[:token]))
      render "kiosk_app/home/show"
    end

    def preview_token
      params[:token].presence
    end
  end
end
