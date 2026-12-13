# frozen_string_literal: true

require "base64"

# Photo du visiteur prise au kiosque (KIO-11, RGPD-03) : seulement si l'entité l'a activée, si le parcours du type
# présente l'écran « photo » et si le visiteur a donné son consentement explicite (case non cochée par défaut ; un
# refus ne bloque jamais l'arrivée). L'image reçue (JPEG en data URL, 2 Mo au plus) est contrôlée par ses octets de
# tête et ses dimensions, puis RÉ-ENCODÉE (libvips) : 800 pixels de côté au plus, métadonnées (EXIF, GPS, appareil)
# retirées ; aucun octet d'origine n'est gardé. Stockée chiffrée sur le passage, purgée selon la règle « photos »
# (30 jours proposés), jamais envoyée par e-mail (NOT-04), vue par la seule réception (consultation journalisée). Le
# consentement est gardé : heure et empreinte du texte exact affiché au visiteur.
module VisitorPhoto
  MAX_BYTES = 2.megabytes
  MAX_SIDE = 800
  DATA_URL = %r{\Adata:image/jpeg;base64,(?<data>[A-Za-z0-9+/]+={0,2})\z}

  class Invalid < StandardError; end

  module_function

  # on_path : l'étape « photo » est sur le chemin rejoué (Journey::Replay) ; nil = quelque part dans le parcours servi.
  def enabled?(tenant, visitor_type, on_path: nil, site_tenant: nil)
    on_path = Journey::Published.for(visitor_type, site_tenant: site_tenant).steps.include?("photo") if on_path.nil?
    tenant.photo_enabled && on_path
  end

  # Texte du consentement dans une langue, avec la durée de conservation de l'entité (règle « photos »).
  def consent_text(tenant, locale)
    days = ActsAsTenant.with_tenant(tenant) { RetentionRule.find_by(data_type: "photos")&.days } || RetentionRule::DEFAULTS.fetch("photos")
    I18n.t("kiosk.photo.consent", locale: locale, entity: tenant.name, days: days)
  end

  # Octets JPEG propres à stocker si une photo consentie doit l'être (nil sinon) ; Invalid si l'image est refusée.
  def prepare(tenant:, visitor_type:, data_url:, consent:, on_path: nil)
    return nil unless enabled?(tenant, visitor_type, on_path: on_path) && consent && data_url.present?

    match = DATA_URL.match(data_url.to_s)
    raise Invalid, "format" unless match

    bytes = Base64.strict_decode64(match[:data])
    check = UploadCheck.call(StringIO.new(bytes), allowed: %w[image/jpeg], max_bytes: MAX_BYTES)
    raise Invalid, check.error.to_s unless check.ok?

    Vips::Image.new_from_buffer(bytes, "").autorot.thumbnail_image(MAX_SIDE, height: MAX_SIDE, size: :down)
               .jpegsave_buffer(Q: 85, strip: true)
  rescue ArgumentError, Vips::Error
    raise Invalid, "unreadable"
  end

  def attach!(check_in, bytes, tenant:, locale:)
    return false if bytes.nil?

    check_in.photo.attach(io: StringIO.new(bytes), filename: "photo.jpg", content_type: "image/jpeg")
    check_in.update!(photo_consent_at: Time.current, photo_consent_sha256: Digest::SHA256.hexdigest(consent_text(tenant, locale)))
    Seuil::Audit.record("check_in.photo_taken", subject: check_in, after: { "consent" => true })
    true
  end
end
