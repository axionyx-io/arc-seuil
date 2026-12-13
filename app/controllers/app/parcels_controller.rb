# frozen_string_literal: true

module App
  # Colis reçus à l'accueil (OPT-01), au poste de la réception : colis à retirer d'un site et colis clos des 7 derniers
  # jours ; enregistrement (destinataire de l'annuaire de l'entité, transporteur, référence, photo de l'étiquette en
  # option) avec avis par e-mail ; remise contre signature ; retour au transporteur. La photo et la signature ne sont
  # servies qu'à la réception, jamais en cache, chaque consultation journalisée.
  class ParcelsController < BaseController
    RECENT_DAYS = 7
    LIST_MAX = 200

    after_action :verify_policy_scoped, only: :index

    # Décodage des images saturé (ImageBudget::Busy, même forme que VIS-13 4c5f0a6) : la photo de l'étiquette est réduite
    # AVANT toute écriture, donc rien n'est enregistré ni annoncé ; à réessayer (ligne 132 de review_LOW_OUVERTS).
    rescue_from ImageBudget::Busy do
      response.set_header("Retry-After", ImageBudget::ACQUIRE_TIMEOUT.to_s)
      render json: { error: "busy", fields: { "_base" => t("app.uploads_busy") } }, status: :service_unavailable
    end

    def index
      authorize Parcel
      sites = current_tenant.sites.order(:name).to_a
      site = params[:site].present? ? sites.find { |s| s.public_id == params[:site].to_s } : default_site(sites)
      raise ActiveRecord::RecordNotFound if site.nil? && params[:site].present?

      scope = policy_scope(Parcel).where(site: site).includes(:recipient_user, :closed_by, label_photo_attachment: :blob)
      awaiting = scope.awaiting.order(:received_at).limit(LIST_MAX)
      closed = scope.closed.where(closed_at: RECENT_DAYS.days.ago..).order(closed_at: :desc).limit(LIST_MAX)
      response.headers["Cache-Control"] = "no-store"
      render json: { sites: sites.map { |s| { public_id: s.public_id, name: s.name } },
                     site: site && { public_id: site.public_id, name: site.name, time_zone: site.time_zone },
                     awaiting: awaiting.map { |p| parcel_json(p) }, closed: closed.map { |p| parcel_json(p) },
                     server_time: Time.current.iso8601(3) }
    end

    # Destinataires possibles : collaborateurs de l'entité dans l'annuaire (3 lettres au moins), sans e-mail ni téléphone.
    def recipients
      authorize Parcel, :create?
      hosts = TenantDirectory.new(current_tenant).search(params[:q], limit: 10)
      render json: { recipients: hosts.map(&:to_h) }
    rescue Seuil::Adapters::Directory::Base::Unavailable
      render json: { error: "directory_unavailable" }, status: :service_unavailable
    end

    def create
      authorize Parcel
      site = current_tenant.sites.find_by_public_id!(params.expect(:site))
      parcel = ParcelDesk.new(actor: current_user).receive!(site: site, recipient_login: params[:recipient].to_s,
                                                            carrier: params[:carrier].to_s, reference: params[:reference].to_s,
                                                            label: params[:label_photo].presence)
      render json: { parcel: parcel_json(parcel) }, status: :created
    rescue Seuil::Adapters::Directory::Base::Unavailable
      render json: { error: "directory_unavailable" }, status: :service_unavailable
    rescue ParcelDesk::Invalid => e
      render json: { error: "invalid", fields: e.errors, details: e.errors.values }, status: :unprocessable_content
    end

    def collect
      parcel = find_parcel
      ParcelDesk.new(actor: current_user).collect!(parcel, signature: params[:signature], collector_name: params[:collector_name])
      render json: { parcel: parcel_json(parcel.reload) }
    rescue ParcelDesk::Invalid => e
      render json: { error: "invalid", fields: e.errors, details: e.errors.values }, status: :unprocessable_content
    end

    def return_to_carrier
      parcel = find_parcel
      ParcelDesk.new(actor: current_user).return!(parcel)
      render json: { parcel: parcel_json(parcel.reload) }
    rescue ParcelDesk::Invalid => e
      render json: { error: "invalid", fields: e.errors, details: e.errors.values }, status: :unprocessable_content
    end

    def label_photo
      parcel = find_parcel
      send_attachment(parcel, parcel.label_photo, "parcel.label_viewed", "etiquette.jpg", "image/jpeg")
    end

    def signature
      parcel = find_parcel
      send_attachment(parcel, parcel.signature, "parcel.signature_viewed", "signature.png", "image/png")
    end

    private

    def find_parcel
      parcel = Parcel.find_by_public_id!(params[:id])
      authorize parcel, :update?
      parcel
    end

    def send_attachment(parcel, attachment, action, filename, type)
      raise ActiveRecord::RecordNotFound unless attachment.attached?

      Seuil::Audit.record(action, subject: parcel)
      response.headers["Cache-Control"] = "no-store"
      response.headers["X-Content-Type-Options"] = "nosniff"
      send_data attachment.download, filename: filename, type: type, disposition: "inline"
    end

    def parcel_json(parcel)
      { id: parcel.public_id, recipient: parcel.recipient_user.name, carrier: parcel.carrier, reference: parcel.reference,
        status: parcel.status, received_at: parcel.received_at.iso8601, notified: parcel.notified_at.present?,
        reminders: parcel.reminders_count, reminders_max: Parcel::MAX_REMINDERS, label_photo: parcel.label_photo.attached?, closed_at: parcel.closed_at&.iso8601,
        closed_by: parcel.closed_by&.name, collector_name: parcel.collector_name, signed: parcel.signature_sha256.present? }
    end
  end
end
