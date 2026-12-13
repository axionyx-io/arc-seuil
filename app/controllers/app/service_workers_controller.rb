# frozen_string_literal: true

module App
  # Service worker du back-office (URG-05, DISP-03) : script public sans donnée, portée « /app » ; il ne met en cache
  # que la liste d'urgence en PDF et la page de repli (app/views/app/service_workers/show.js.erb).
  class ServiceWorkersController < ActionController::Base
    skip_forgery_protection # script public et statique (comme le service worker du kiosque)

    def show
      response.headers["Service-Worker-Allowed"] = "/app"
      response.headers["Cache-Control"] = "no-cache"
      render template: "app/service_workers/show", formats: :js, layout: false, content_type: "text/javascript"
    end
  end
end
