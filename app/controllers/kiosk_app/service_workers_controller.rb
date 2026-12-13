# frozen_string_literal: true

module KioskApp
  # Service worker du kiosque (KIO-15, PERF-02) : script public (aucune donnée), portée « /kiosk » autorisée par
  # Service-Worker-Allowed pour couvrir la page /kiosk elle-même, et non seulement /kiosk/….
  class ServiceWorkersController < ActionController::Base
    # Script public et statique : la protection contre les réponses JavaScript inter-origines (CSRF) le refuserait
    # au navigateur (422), comme Rails::PwaController la saute pour le même usage.
    skip_forgery_protection

    def show
      response.headers["Service-Worker-Allowed"] = "/kiosk"
      response.headers["Cache-Control"] = "no-cache"
      render template: "pwa/service-worker", formats: :js, layout: false, content_type: "text/javascript"
    end
  end
end
