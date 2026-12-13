# frozen_string_literal: true

require "prawn"

# Étiquette visiteur (REC-07) au format du support du site (62 × 100 mm par défaut, Q3), selon le modèle du type de
# visiteur (REC-10) : champs choisis et leur ordre parmi logo du thème du site, entité, nom du visiteur, entreprise,
# hôte, date (fuseau du site), type de visiteur et photo consentie (KIO-11) ; QR de sortie toujours imprimé (jeton
# signé QrToken :departure, valable sous l'entité et jusqu'à la fin de la journée du site). Rien d'autre : ni e-mail,
# ni téléphone, ni motif de visite. `LabelPdf.preview` imprime le modèle avec un visiteur fictif, sans QR valable.
class LabelPdf
  # Étiquette imprimée (G5 Axionyx de 55fa3955 et 02h15) : l'image du QR garde 2 modules de marge (taille de module
  # d'avant : 4 dans l'image la rétréciraient), et la mise en page laisse le reste de la zone de silence de la norme
  # (QrImage::QUIET_ZONE, 4 modules) EN PAPIER BLANC : au-dessus jusqu'au dernier champ, au-dessous jusqu'à la légende,
  # sur les côtés jusqu'au bord. Mesuré dans le PDF par spec/services/label_pdf_spec.rb.
  LABEL_QUIET_ZONE = 2

  MM = 72 / 25.4
  QR_MIN = 15 * MM
  TEXT = { "tenant" => [ 7, :normal ], "name" => [ 14, :bold ], "company" => [ 9, :normal ], "host" => [ 8, :normal ],
           "date" => [ 8, :normal ], "visitor_type" => [ 8, :bold ] }.freeze
  IMAGE_TYPES = %w[image/png image/jpeg].freeze

  Content = Struct.new(:fields, :texts, :logo, :photo, :qr, keyword_init: true)

  def initialize(check_in, locale: check_in.tenant.default_locale)
    @locale = locale
    @site_tenant = check_in.site.site_tenant_for(check_in.tenant)
    @settings = @site_tenant&.site_settings || SiteSettings.new
    @public_id = check_in.public_id
    @content = I18n.with_locale(locale) { content_for(check_in) }
  end

  # Aperçu du modèle d'un type (éditeur, REC-10) : visiteur fictif, photo remplacée par un cadre, QR d'exemple.
  def self.preview(visitor_type, site_tenant, host_name:, fields: visitor_type.label_layout, locale: I18n.locale)
    allocate.tap { |pdf| pdf.send(:setup_preview, visitor_type, site_tenant, host_name, fields, locale) }
  end

  # Le logo du thème s'imprime en PNG ou JPEG ; un SVG (accepté par le thème) n'est pas imprimé : l'éditeur le signale.
  def self.printable_logo?(logo) = logo.attached? && IMAGE_TYPES.include?(logo.blob.content_type)

  def size_mm = [ @settings.label_width_mm, @settings.label_height_mm ]

  def filename = "etiquette-#{@public_id.first(8)}.pdf"

  def render
    width, height = size_mm.map { |mm| mm * MM }
    margin = 3 * MM
    pdf = Prawn::Document.new(page_size: [ width, height ], margin: margin, info: { Title: "Arc Seuil", Creator: "Arc Seuil" })
    @print = PdfFonts.apply!(pdf) # nom du visiteur dans toute écriture (revue review_rec10_audit, MEDIUM)
    I18n.with_locale(@locale) { draw(pdf, width - (2 * margin)) }
    pdf.render
  end

  private

  def content_for(check_in)
    visitor = check_in.visitor
    texts = { "tenant" => check_in.tenant.name, "name" => visitor.full_name, "company" => check_in.shown_company,
              "host" => I18n.t("labels.host", name: check_in.visit.host_user.name),
              "date" => I18n.l(check_in.arrived_at.in_time_zone(check_in.site.zone).to_date, format: :long),
              "visitor_type" => check_in.visit.visitor_type.name }
    photo = check_in.photo.attached? && check_in.photo_consent_at.present? ? check_in.photo.download : nil # KIO-11 : consentie seulement
    Content.new(fields: check_in.visit.visitor_type.label_layout, texts: texts, logo: logo_bytes, photo: photo,
                qr: QrToken.departure(check_in))
  end

  def setup_preview(visitor_type, site_tenant, host_name, fields, locale)
    @locale = locale
    @site_tenant = site_tenant
    @settings = site_tenant&.site_settings || SiteSettings.new
    @public_id = "apercu00"
    @content = I18n.with_locale(locale) do
      texts = { "tenant" => site_tenant&.tenant&.name, "name" => I18n.t("labels.preview_name"), "company" => I18n.t("labels.preview_company"),
                "host" => I18n.t("labels.host", name: host_name), "date" => I18n.l(site_tenant&.site&.zone&.today || Date.current, format: :long), # jour du SITE
                "visitor_type" => visitor_type.name }
      Content.new(fields: fields, texts: texts, logo: logo_bytes, photo: :placeholder, qr: "apercu")
    end
  end

  def logo_bytes
    logo = @site_tenant&.logo
    logo && self.class.printable_logo?(logo) ? logo.download : nil
  end

  # Mise en page en zones fixes, dans l'ordre du modèle (text_box, rétrécissement) : toujours UNE page. La place du QR
  # (15 mm au moins, plus sa légende) est réservée d'abord ; un champ qui ne tient plus au-dessus n'est pas imprimé.
  # Le QR n'est omis que sur un support trop petit pour 15 mm (le nom et l'hôte suffisent alors).
  def draw(pdf, inner)
    reserve = pdf.bounds.height >= QR_MIN + 40 ? QR_MIN + 14 : 0
    top = pdf.bounds.top
    @content.fields.each do |field|
      height = field_height(field, inner)
      next if height.nil?
      break if top - height < pdf.bounds.bottom + reserve

      draw_field(pdf, field, top, inner, height)
      top -= height
    end
    draw_qr(pdf, inner, top) if reserve.positive?
  end

  def field_height(field, inner)
    case field
    when "logo" then @content.logo && 10 * MM
    when "photo" then @content.photo && [ 22 * MM, inner ].min
    else @content.texts[field].present? ? TEXT.fetch(field).first * 1.3 : nil
    end
  end

  def draw_field(pdf, field, top, inner, height)
    case field
    when "logo" then pdf.image StringIO.new(@content.logo), fit: [ inner, height - 2 ], at: [ 0, top ]
    when "photo" then draw_photo(pdf, top, inner, height)
    else
      size, style = TEXT.fetch(field)
      pdf.text_box @print.(@content.texts[field]), at: [ 0, top ], width: inner, height: height, size: size, style: style, overflow: :shrink_to_fit
    end
  end

  def draw_photo(pdf, top, inner, height)
    side = height - 2
    left = (inner - side) / 2
    return pdf.image(StringIO.new(@content.photo), fit: [ side, side ], at: [ left, top ]) unless @content.photo == :placeholder

    pdf.stroke_rectangle [ left, top ], side, side
    pdf.text_box @print.(I18n.t("labels.preview_photo")), at: [ left, top - (side / 2) + 4 ], width: side, height: 10, size: 6, align: :center
  end

  # Côté du carré de l'image : la largeur utile quand elle suffit (taille de module d'avant), sinon ce qui laisse, en plus
  # des 2 modules de l'image, les 2 modules de papier blanc manquants au-dessus, au-dessous (avant la légende de 10 pt)
  # et jusqu'aux bords de l'étiquette.
  def draw_qr(pdf, inner, top)
    cells = QrImage.module_count(@content.qr) + (2 * LABEL_QUIET_ZONE)
    extra = QrImage::QUIET_ZONE - LABEL_QUIET_ZONE + 0.25 # quart de module de sûreté : hauteur des glyphes, arrondis de pixels
    margin = pdf.bounds.absolute_left
    qr = [ inner, (inner + (2 * margin)) * cells / (cells + (2 * extra)), (top - pdf.bounds.bottom - 10) * cells / (cells + (2 * extra)) ].min
    gap = extra * qr / cells
    pdf.image StringIO.new(QrImage.png(@content.qr, size: 400, quiet_zone: LABEL_QUIET_ZONE)), at: [ (inner - qr) / 2, top - gap ], width: qr
    pdf.text_box @print.(I18n.t("labels.departure")), at: [ 0, top - gap - qr - gap ], width: inner, height: 10, size: 6, align: :center,
                                                       overflow: :shrink_to_fit
  end
end
