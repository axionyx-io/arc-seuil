# frozen_string_literal: true

module KioskApp
  # Départ au kiosque (KIO-07) : enregistrement du départ par jeton de sortie (QR, ou e-mail exact retrouvé par
  # IdentificationsController#departure, V2-3) ; plus aucune recherche par nom (KIO-09, V2-3). Réponse : la salutation
  # d'au revoir (V2-4) ; débit limité par appareil ; refus neutres.
  class DeparturesController < BaseController
    include TenantScoped

    rescue_from QrToken::Rejected do
      render json: { error: "not_found" }, status: :not_found
    end

    def create
      departure = KioskDeparture.new(site: current_site, tenant: chosen_tenant, token: params.expect(:token)).leave!
      ArrivalRecorder.after_departure!(departure.check_in)
      # Salutation d'au revoir (V2-4) et badge numéroté à rendre à l'accueil (V2-13, mode « number » ; le visiteur l'a en
      # main, ce n'est pas un nom).
      render json: { left: true, greeting: VisitorGreeting.for_check_in(departure.check_in, chosen_tenant.locales),
                     badge_number: BadgeNumber.to_return(departure.check_in) }, status: :created
    end
  end
end
