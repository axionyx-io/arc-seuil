# frozen_string_literal: true

# Questionnaire de pré-visite et dépôt de documents (VIS-13), par le lien « questionnaire » envoyé avec l'invitation :
# réponses aux champs personnalisés du type (mêmes règles que le formulaire du kiosque, FormAnswers), et un document par
# demande du type (PDF, JPEG ou PNG reconnu par ses octets de tête, 5 Mo au plus), remplacé s'il est redéposé. Tout est
# contrôlé avant la moindre écriture ; une demande obligatoire sans document (ni nouveau ni déjà déposé) refuse l'envoi.
# Réponses chiffrées sur la participation, fichiers chiffrés ; audit sans valeur ni nom de fichier.
# Images (revue review_kio11_audit_vis13_photo, MEDIUM ; G5 Axionyx et revue secu_830575b du 13/11) : la page réduit
# une photo de téléphone à 2400 px avant l'envoi ; le serveur accepte une image dans le budget d'ImageBudget (40 Mpx,
# 8000 px de côté, 4096 pour un PNG entrelacé ou un JPEG progressif, jugé sur l'en-tête sans décoder), puis la
# RÉ-ENCODE par libvips comme la photo du kiosque (KIO-11) : STORED_MAX_SIDE pixels au plus, orientation appliquée,
# métadonnées (EXIF, GPS, appareil) retirées ; aucun octet d'origine n'est gardé. La limite de 5 Mo par fichier (CDC)
# ne change pas. Les PDF sont gardés tels quels.
class PreVisitQuestionnaire
  class Invalid < StandardError
    attr_reader :errors

    def initialize(errors)
      @errors = errors
      super("questionnaire refusé")
    end
  end

  EXTENSIONS = { "application/pdf" => ".pdf", "image/jpeg" => ".jpg", "image/png" => ".png" }.freeze
  STORED_MAX_SIDE = 2400

  def initialize(participation)
    @participation = participation
    @type = participation.visit.visitor_type
  end

  # Ce que la page du visiteur affiche : champs personnalisés visibles, demandes de documents (et ce qui est déjà déposé).
  def present(locale = I18n.locale)
    fields = @type.questionnaire ? @type.form_fields.reject(&:standard?).reject(&:hidden?) : []
    uploaded = @participation.documents.pluck(:request_key)
    {
      fields: fields.map do |field|
        { key: field.key, kind: field.kind, required: field.required?, label: field.label(locale),
          options: Array(field.options).map { |o| { value: o["value"], label: o.dig("label_i18n", locale.to_s).presence || o["value"] } } }
      end,
      documents: Array(@type.document_requests).map do |request|
        { key: request["key"], label: @type.document_label(request, locale), required: request["required"], uploaded: uploaded.include?(request["key"]) }
      end,
      answers: @participation.questionnaire_answers,
      submitted_at: @participation.questionnaire_at&.iso8601,
      max_bytes: VisitorDocument::MAX_BYTES
    }
  end

  def submit!(answers:, files:)
    errors = {}
    form = FormAnswers.new(@type, answers, screens: %w[form])
    errors.merge!(form.errors) if @type.questionnaire && !form.valid?
    accepted = checked_files(files, errors)
    missing = Array(@type.document_requests).select { |r| r["required"] && !accepted.key?(r["key"]) && !@participation.documents.exists?(request_key: r["key"]) }
    missing.each { |request| errors["document_#{request["key"]}"] ||= I18n.t("app.forms.blank") }
    raise Invalid, errors if errors.any?

    ActiveRecord::Base.transaction do
      @participation.update!(questionnaire_data: (form.custom.to_json if @type.questionnaire), questionnaire_at: Time.current)
      accepted.each do |key, file|
        @participation.documents.where(request_key: key).destroy_all
        document = @participation.documents.create!(request_key: key, uploaded_at: Time.current)
        document.file.attach(io: file, filename: "#{key}#{EXTENSIONS.fetch(@types.fetch(key))}", content_type: @types.fetch(key))
      end
      Seuil::Audit.record("questionnaire.submitted", subject: @participation.visit,
                                                     after: { "answers" => form.custom.size, "documents" => accepted.keys })
    end
    self
  end

  private

  # Fichiers des demandes connues seulement ; type par les octets de tête, jamais par l'extension ni le navigateur.
  def checked_files(files, errors)
    @types = {}
    keys = Array(@type.document_requests).map { |r| r["key"] }
    files.to_h.slice(*keys).each_with_object({}) do |(key, file), accepted|
      next if file.blank?

      check = UploadCheck.call(file, allowed: VisitorDocument::TYPES, max_bytes: VisitorDocument::MAX_BYTES, max_side: ImageBudget::MAX_SIDE)
      unless check.ok?
        errors["document_#{key}"] = upload_error(check.error, ImageBudget::MAX_SIDE)
        next
      end

      clean, refused_side = cleaned(file, check.content_type)
      if clean
        accepted[key] = clean
        @types[key] = check.content_type
      else
        errors["document_#{key}"] = upload_error(:dimensions, refused_side)
      end
    end
  end

  # PDF tel quel ; image dans le budget ré-encodée sans métadonnées (StringIO). Sinon [nil, côté maximal applicable].
  def cleaned(file, content_type)
    file.rewind if file.respond_to?(:rewind)
    return [ file, nil ] if content_type == "application/pdf"

    bytes = file.read.to_s.b
    side = ImageBudget.refusal(content_type, bytes)
    return [ nil, side ] if side # refusé sur l'en-tête : jamais décodé

    [ StringIO.new(ImageBudget.reencode(content_type, bytes, STORED_MAX_SIDE)), nil ]
  rescue Vips::Error
    [ nil, ImageBudget::MAX_SIDE ]
  end

  def upload_error(error, side)
    if error == :dimensions
      return I18n.t("app.admin.uploads.dimensions_max", side: side, megapixels: ImageBudget::MAX_PIXELS / 1_000_000)
    end

    I18n.t("app.admin.uploads.#{error}", max: VisitorDocument::MAX_BYTES / 1.megabyte)
  end
end
