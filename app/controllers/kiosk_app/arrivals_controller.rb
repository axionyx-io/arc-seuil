# frozen_string_literal: true

module KioskApp
  # Arrivée d'un visiteur pré-annoncé (KIO-03) par jeton d'arrivée (QR de l'invitation ou résultat de recherche).
  # `lookup` rend l'étiquette « Marie C. » à confirmer (V2-4, décision de 22h00) ; `create` enregistre le passage.
  # Refus neutres (404, même réponse qu'un QR inconnu), motif journalisé (kiosk.qr_rejected).
  class ArrivalsController < BaseController
    include TenantScoped
    allow_remote :lookup, consumes: :create # KIO-14
    include SignatureParams
    include ArrivalResponse

    rescue_from QrToken::Rejected do
      render json: { error: "not_found" }, status: :not_found
    end

    # Passage déjà ouvert à ce nom (URG-01, REC-05) : message neutre, sans heure ni détail ; rien n'est enregistré.
    rescue_from ArrivalRecorder::AlreadyPresent do
      # Journalisé sans nom ni e-mail ; portée de l'entité passée explicitement.
      Seuil::Audit.record("kiosk.walkin_refused", tenant: chosen_tenant, subject: current_site,
                                                  after: { "site" => current_site.public_id, "reason" => "already_present", "kind" => "expected" })
      render json: { error: "already_present", fields: { "_base" => "already_present" } }, status: :conflict
    end

    rescue_from KioskArrival::Invalid do |error|
      render json: { error: "invalid", fields: error.errors }, status: :unprocessable_content
    end

    def lookup
      arrival = new_arrival.resolve!
      # Décision de 22h00, (2) : avant « Est-ce bien vous ? », l'étiquette seule (« Marie C. ») ; salutation, hôte et type
      # viennent de la confirmation (IdentificationsController#confirm), avec les faits du lot 14.
      render json: { candidates: [ { ref: params.expect(:token).to_s, label: KioskIdentification.label(arrival.visit_visitor.visitor) } ] }
    end

    def create
      arrival = new_arrival.arrive!
      notify_host(arrival.check_in)
      render json: arrival_json(arrival.check_in), status: :created
    end

    private

    def new_arrival
      KioskAnnouncedArrival.new(site: current_site, kiosk: current_kiosk, tenant: chosen_tenant, token: params.expect(:token),
                                signature: signature_params, tasks: Array(params[:tasks]).map(&:to_s).grep(/\At\d{1,2}\z/),
                                safety_viewed: safety_viewed?, photo: photo_params,
                                sms_reminders: SmsConsent.param(params[:sms_reminders]))
    end
  end
end
