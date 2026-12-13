# frozen_string_literal: true

module KioskApp
  # Accès Wi-Fi affiché au récapitulatif pour un visiteur sans adresse e-mail (NOT-03, Q-L2-4) : autorisé par le jeton
  # de sortie du récapitulatif (finalité :departure, entité choisie, site de la tablette, passage ouvert) ; « pending »
  # tant que l'identifiant n'est pas créé (job) ; jamais pour un identifiant envoyé par e-mail ; jamais en cache.
  class WifiController < BaseController
    include TenantScoped
    allow_remote :show # KIO-14 : accès Wi-Fi affiché au récapitulatif du téléphone

    rescue_from QrToken::Rejected do
      render json: { error: "not_found" }, status: :not_found
    end

    def show
      payload = QrToken.verify!(params.expect(:token), :departure)
      raise QrToken::Rejected, "tenant" unless payload.tenant_public_id == chosen_tenant.public_id

      check_in = CheckIn.find_by(public_id: payload.public_id)
      raise QrToken::Rejected, "unknown" unless check_in && check_in.site_id == current_site.id && check_in.left_at.nil?

      record = GuestWifi.displayable(check_in)
      return render(json: { status: "pending" }) if record.nil? && check_in.wifi_credential.nil?
      raise QrToken::Rejected, "unavailable" if record.nil?

      render json: { status: "ready" }.merge(GuestWifi.display_json(record))
    end
  end
end
