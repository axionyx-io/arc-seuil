# frozen_string_literal: true

# Colis au poste d'accueil (OPT-01) : enregistrement, remise signée, retour au transporteur, sous la portée de l'entité.
# - Le destinataire est un collaborateur de l'entité trouvé dans l'annuaire (TenantDirectory : jamais une personne
#   d'une autre entité), projeté dans users à l'enregistrement comme l'hôte d'une visite (VIS-02).
# - La photo de l'étiquette est facultative : JPEG ou PNG contrôlé par ses octets (UploadCheck), ré-encodé en JPEG
#   sans métadonnées (position GPS d'un téléphone comprise), 1600 px au plus.
# - La remise exige une signature au doigt (SignaturePng : décodée, non vierge, réécrite) ; son empreinte est figée.
# - Avis au destinataire par Notifier (e-mail sans référence d'envoi ni photo, NOT-04), APRÈS l'enregistrement.
# Chaque acte est journalisé sans nom (parcel.received, parcel.collected, parcel.returned).
class ParcelDesk
  class Invalid < StandardError
    attr_reader :errors

    def initialize(errors)
      @errors = errors
      super(errors.keys.join(","))
    end
  end

  SIGNATURE_DATA_URL = %r{\Adata:image/png;base64,([A-Za-z0-9+/=]+)\z}
  SIGNATURE_MAX_BYTES = 300.kilobytes

  def initialize(actor:, tenant: ActsAsTenant.current_tenant)
    @actor = actor
    @tenant = tenant
  end

  def receive!(site:, recipient_login:, carrier:, reference: nil, label: nil)
    errors = {}
    person = TenantDirectory.new(@tenant).person(recipient_login.to_s.strip.downcase) if recipient_login.present?
    errors["recipient"] = I18n.t("app.forms.invalid") unless person
    photo = label.present? ? label_jpeg(label) : nil
    errors["label_photo"] = I18n.t("app.parcels.label_invalid") if photo == false
    raise Invalid, errors if errors.any?

    recipient = User.find_by(login: person.login) || Authentication::DirectorySync.new.upsert(person)
    parcel = Parcel.new(site: site, recipient_user: recipient, carrier: carrier.to_s.strip, reference: reference.to_s.strip.presence,
                        received_at: Time.current, received_by: @actor)
    raise Invalid, parcel.errors.to_hash.transform_keys(&:to_s).transform_values(&:first) unless parcel.valid?

    Parcel.transaction do
      parcel.save!
      parcel.label_photo.attach(io: StringIO.new(photo), filename: "etiquette.jpg", content_type: "image/jpeg") if photo
      # Jamais le transporteur (texte libre) dans le journal : ajout seul, jamais purgé (revue sécurité 965f1d9, LOW).
      Seuil::Audit.record("parcel.received", subject: parcel, after: { "site" => site.public_id, "label_photo" => photo.present? })
    end
    notify!(parcel, "parcel_received")
    parcel
  end

  # Remise au destinataire (ou à la personne qu'il envoie, nom facultatif) contre signature au poste d'accueil.
  def collect!(parcel, signature:, collector_name: nil)
    png = signature_png(signature)
    raise Invalid, { "signature" => I18n.t("app.parcels.signature_required") } if png.nil?

    close!(parcel, "collected") do
      parcel.signature.attach(io: StringIO.new(png), filename: "signature.png", content_type: "image/png")
      parcel.update!(signature_sha256: Digest::SHA256.hexdigest(png), collector_name: collector_name.to_s.strip.presence)
      { "by_recipient" => parcel.collector_name.nil? }
    end
  end

  # Colis refusé ou rendu au transporteur : clos sans signature.
  def return!(parcel)
    close!(parcel, "returned") { {} }
  end

  # Avis ou relance : UN SEUL e-mail (Seuil V2 point 11, Axionyx 02/12 : « mettre la personne derrière l'accueil en copie » ;
  # décisions Q9, E4, E5 d'Axionyx). À = le destinataire ; Cc = l'adresse d'accueil du site (à défaut, la personne qui a
  # enregistré le colis) et son assistant (NOT-05). Destinataire sans adresse : l'accueil devient le destinataire principal
  # et le texte le signale (host_missing). Une seule ligne `notifications`, quota compté une fois. Rend 1, ou 0 si personne
  # n'a d'adresse.
  def self.notify!(parcel, action)
    addresses = addresses(parcel)
    return 0 if addresses[:to].nil?

    Notifier.email(mailer: "ParcelMailer", action: action, to: addresses[:to], cc: addresses[:cc], locale: parcel.tenant.default_locale,
                   visit: nil, params: { parcel: parcel, host_missing: addresses[:host_missing] })
    1
  end

  def self.addresses(parcel)
    user = parcel.recipient_user
    host = NotificationPreference.parcel_recipient_email(user)
    reception = parcel.site.site_tenant_for(parcel.tenant)&.site_settings&.reception_email.presence ||
                NotificationPreference.parcel_recipient_email(parcel.received_by)
    delegate = NotificationPreference.parcel_delegate_email(user)
    to = host || reception || delegate
    { to: to, cc: ([ reception, delegate ].compact.uniq - [ to ]), host_missing: host.nil? && to.present? }
  end

  private

  # Avis de réception APRÈS l'enregistrement : une erreur d'envoi ne rend jamais une 500 sur un colis déjà enregistré
  # (double saisie) ; elle est journalisée sans donnée personnelle et la relance horaire reprend (revue de 4c96cdb, LOW).
  def notify!(parcel, action)
    parcel.update!(notified_at: Time.current) if self.class.notify!(parcel, action).positive?
  rescue StandardError => e
    Rails.logger.error({ event: "parcel.notify_failed", parcel: parcel.public_id, action: action, error: e.class.name }.to_json)
    nil
  end

  # Clôture sous verrou : un colis déjà remis ou rendu ne l'est pas une seconde fois (deux postes, double clic).
  def close!(parcel, status)
    Parcel.transaction do
      parcel.lock!
      raise Invalid, { "status" => I18n.t("app.parcels.already_closed") } unless parcel.awaiting?

      details = yield
      parcel.update!(status: status, closed_at: Time.current, closed_by: @actor)
      Seuil::Audit.record("parcel.#{status}", subject: parcel, after: details.merge("site" => parcel.site.public_id))
    end
    parcel
  end

  # JPEG propre de l'étiquette, ou false si le fichier est refusé. Budget de décodage d'ImageBudget (revues de 4c96cdb et
  # d0809a2, LOW) : une photo de téléphone de 24 Mpx (5712 px) passe, réduite à LABEL_MAX_SIDE ; jugée sur l'en-tête
  # avant tout décodage, orientation appliquée, métadonnées retirées.
  def label_jpeg(file)
    check = UploadCheck.call(file, allowed: %w[image/jpeg image/png], max_bytes: Parcel::LABEL_MAX_BYTES, max_side: ImageBudget::MAX_SIDE)
    return false unless check.ok?

    file.rewind if file.respond_to?(:rewind)
    bytes = file.read.to_s.b
    return false if ImageBudget.refusal(check.content_type, bytes)

    reduced = ImageBudget.reencode(check.content_type, bytes, Parcel::LABEL_MAX_SIDE)
    check.content_type == "image/jpeg" ? reduced : Vips::Image.new_from_buffer(reduced, "").jpegsave_buffer(Q: 82, strip: true)
  rescue Vips::Error
    false
  end

  def signature_png(data_url)
    return nil unless data_url.is_a?(String) && data_url.bytesize <= (SIGNATURE_MAX_BYTES * 4 / 3) + 64

    match = data_url.match(SIGNATURE_DATA_URL)
    bytes = match && Base64.strict_decode64(match[1])
    check = bytes && UploadCheck.call(StringIO.new(bytes), allowed: %w[image/png], max_bytes: SIGNATURE_MAX_BYTES, max_side: 2048)
    check&.ok? ? SignaturePng.clean(bytes) : nil
  rescue ArgumentError
    nil
  end
end
