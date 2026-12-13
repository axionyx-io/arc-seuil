# frozen_string_literal: true

# Signature des règlements au kiosque (KIO-05) : règlements actifs de l'entité présentés sur ce site
# (SiteSettings#policy_kinds), moins ceux que le visiteur a déjà signés dans leur version courante et dont la
# signature est encore valable. Une signature au doigt (PNG) vaut pour l'ensemble présenté ; elle est enregistrée
# par règlement, avec sa version et son échéance, image chiffrée au repos. Sous la portée de l'entité choisie.
class PolicySigning
  IMAGE_MAX_BYTES = 300.kilobytes
  DATA_URL = %r{\Adata:image/png;base64,([A-Za-z0-9+/=]+)\z}

  # `remote` : session du TÉLÉPHONE (KIO-14) : aucune signature existante ne dispense, tout est exigé comme pour un
  # nouveau visiteur (garde du 27/11, MEDIUM 2 ; décision Axionyx 02/12 22h00, point 1).
  def self.pending(site_tenant, visitor, remote: Current.kiosk_remote.present?)
    kinds = TextsPart.policy_kinds(site_tenant) # publiés (revue de b039526e, t1)
    # En vigueur pour les visiteurs = version PUBLIÉE (part « texts », décision d'Axionyx du 02/12 21h52), partout :
    # tablette, poste d'accueil, lien de signature ; sans aucune publication, la version active (lecture directe).
    scope = TextsPart.policies(site_tenant)
    current = scope.where(kind: kinds).order(:kind, version: :desc).group_by(&:kind).values.map(&:first)
    return current if remote || visitor.nil? || visitor.new_record?

    signed = Signature.valid_at(Time.current).where(visitor_id: visitor.id, policy_id: current.map(&:id)).pluck(:policy_id)
    current.reject { |policy| signed.include?(policy.id) }
  end

  attr_reader :policies

  # `accepted` : [{ "id" => public_id, "version" => n }] tels qu'affichés au visiteur ; `image` : data URL PNG.
  # `visitor_for_dispense` : visiteur reconnu avec certitude (jeton d'arrivée, ou même nom + même e-mail) ; lui seul
  # peut être dispensé par une signature valable. Sinon tous les règlements sont présentés (relecture b09).
  # `kinds` : genres exigés par le chemin rejoué (Journey::Replay#path_policy_kinds) ; nil = tous ceux en attente.
  # `remote` : depuis le téléphone, jamais de dispense (voir PolicySigning.pending).
  def initialize(site_tenant:, visitor_for_dispense:, image:, accepted:, locale: I18n.locale, kinds: nil,
                 remote: Current.kiosk_remote.present?)
    @policies = self.class.pending(site_tenant, visitor_for_dispense, remote: remote)
    @policies = @policies.select { |policy| kinds.include?(policy.kind) } if kinds
    @locale = Tenant::SUPPORTED_LOCALES.include?(locale.to_s) ? locale.to_s : I18n.default_locale.to_s
    @image = image.to_s
    @accepted = Array(accepted).map { |a| a.to_h.stringify_keys }
  end

  # Lève KioskArrival::Invalid si des règlements restent à signer sans signature conforme, ou si le visiteur n'a
  # pas vu la version courante (règlement modifié pendant le parcours).
  def validate!
    return if @policies.empty?

    raise KioskArrival::Invalid, { "signature" => I18n.t("kiosk.policies.signature_required") } if png.nil?

    shown = @accepted.to_h { |a| [ a["id"].to_s, a["version"].to_i ] }
    return if @policies.all? { |policy| shown[policy.public_id] == policy.version }

    raise KioskArrival::Invalid, { "policy" => I18n.t("kiosk.policies.changed") }
  end

  # Enregistre la signature de `visitor` pour chaque règlement présenté ; `check_in` est nul pour une signature à
  # l'avance par lien (VIS-05).
  def record!(visitor:, check_in: nil, via: "kiosk")
    validate!
    return [] if @policies.empty?

    now = Time.current
    image_sha256 = Digest::SHA256.hexdigest(png)
    @policies.map do |policy|
      # ADM-13 : par le lien, la signature porte la langue du texte réellement affiché (repli compris, annoncé par la page)
      # et l'empreinte est celle de CE texte (titre et corps de la langue affichée, V2-Qf) : c'est ce que vérifie
      # Signature#intact?. Le kiosque garde la langue de son parcours. Les signatures déjà enregistrées ne sont jamais
      # réécrites (ajout seul).
      locale = via == "link" ? policy.shown_locale(@locale) : @locale
      signature = Signature.new(visitor: visitor, policy: policy, policy_version: policy.version, signed_at: now,
                                expires_at: now + policy.validity_days.days, check_in: check_in, via: via, locale: locale,
                                policy_sha256: policy.content_sha256(locale), image_sha256: image_sha256)
      signature.image.attach(io: StringIO.new(png), filename: "signature.png", content_type: "image/png")
      signature.save!
      Seuil::Audit.record("policy.signed", subject: signature, after: { "kind" => policy.kind, "version" => policy.version, "via" => via })
      signature
    end
  end

  private

  # Image ré-encodée (SignaturePng : décodée, non vierge, réécrite sans octet parasite) ; nil sinon.
  def png
    return @png if defined?(@png)

    # Taille bornée avant tout décodage (base64 : 4 caractères pour 3 octets).
    return @png = nil if @image.bytesize > (IMAGE_MAX_BYTES * 4 / 3) + 64

    match = @image.match(DATA_URL)
    bytes = match && Base64.strict_decode64(match[1])
    check = bytes && UploadCheck.call(StringIO.new(bytes), allowed: %w[image/png], max_bytes: IMAGE_MAX_BYTES, max_side: 2048)
    @png = check&.ok? ? SignaturePng.clean(bytes) : nil
  rescue ArgumentError
    @png = nil
  end
end
