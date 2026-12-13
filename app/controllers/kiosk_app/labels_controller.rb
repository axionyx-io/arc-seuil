# frozen_string_literal: true

module KioskApp
  # Étiquette du visiteur qui vient d'arriver (REC-07, INT-06 « navigateur ») : PDF ouvert par l'iPad, imprimé par
  # AirPrint. Autorisé par le jeton de sortie du récapitulatif (finalité :departure, entité choisie, site de la
  # tablette, passage encore ouvert) ; refus neutres ; jamais en cache.
  class LabelsController < BaseController
    include TenantScoped

    # Au kiosque, l'étiquette (photo comprise) ne sort que juste après l'arrivée : le jeton de sortie imprimé sur le badge
    # ne permet pas de la réimprimer plus tard (revue sécurité C11) ; la réception garde la réimpression (« Sur site »).
    PRINT_WINDOW = 10.minutes

    rescue_from QrToken::Rejected do
      head :not_found
    end

    def show
      payload = QrToken.verify!(params.expect(:token), :departure)
      raise QrToken::Rejected, "tenant" unless payload.tenant_public_id == chosen_tenant.public_id

      check_in = CheckIn.find_by(public_id: payload.public_id)
      raise QrToken::Rejected, "unknown" unless check_in && check_in.site_id == current_site.id && check_in.left_at.nil?
      raise QrToken::Rejected, "late" if check_in.arrived_at < PRINT_WINDOW.ago

      label = LabelPdf.new(check_in)
      Seuil::Audit.record("label.printed", subject: check_in, after: { "origin" => "kiosk", "adapter" => "browser" })
      send_data label.render, filename: label.filename, type: "application/pdf", disposition: "inline"
    end
  end
end
