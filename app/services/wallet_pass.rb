# frozen_string_literal: true

# Pass visiteur pour Apple Wallet et Google Wallet (OPT-03, CDC §5.9 l. 553) : le pass porte le MÊME jeton signé que le
# QR de l'invitation (QrToken :arrival), jamais un identifiant en clair (numéro de série = empreinte HMAC). Contenu
# minimal : entité, site, date et heure (fuseau du site) ; ni nom du visiteur, ni coordonnées.
# Configuration (au nom d'Axionyx, jamais versionnée) :
# - Apple : SEUIL_WALLET_APPLE_PASS_TYPE_ID, SEUIL_WALLET_APPLE_TEAM_ID, SEUIL_WALLET_APPLE_CERT, SEUIL_WALLET_APPLE_KEY,
#   SEUIL_WALLET_APPLE_WWDR (chemins de fichiers PEM), SEUIL_WALLET_APPLE_KEY_PASSWORD (facultatif) ;
# - Google : SEUIL_WALLET_GOOGLE_ISSUER_ID, SEUIL_WALLET_GOOGLE_SERVICE_ACCOUNT, SEUIL_WALLET_GOOGLE_KEY (chemin PEM).
# Sans configuration, aucun lien n'est proposé. Mode « unverified » tant que le compte n'a pas été éprouvé chez
# Apple ou Google (pièce extérieure : compte développeur Apple et compte émetteur Google Wallet d'Axionyx).
module WalletPass
  LINK_PURPOSE = :wallet

  module_function

  def apple_configured? = Apple.config.present?
  def google_configured? = Google.config.present?

  # Instance de démonstration sans compte Apple ni Google (audit neutre du 26/11, ROUGE OPT-03 : « Non configuré ») : un
  # APERÇU du pass, dit « simulation », remplace les liens ; aucun pass n'est signé ni ajouté à un portefeuille.
  def simulated? = Seuil::Demo.enabled? && !apple_configured? && !google_configured?

  def mode(kind)
    return "simulated" if simulated?

    (kind == :apple ? apple_configured? : google_configured?) ? "unverified" : "absent"
  end

  # Lignes de l'écran Intégrations (INT-01 à 07, OPT-03) : jamais « réel » tant que le compte n'a pas été éprouvé.
  def describe
    { apple: "Apple Wallet", google: "Google Wallet" }.map do |kind, label|
      { domain: "wallet_#{kind}", adapter: kind == :apple ? "pkpass" : "google_jwt", label: label, simulated: simulated?, mode: mode(kind) }
    end
  end

  # Lien de téléchargement du pass, jeton CHIFFRÉ (Seuil::SealedToken, observation du 28/11 ; l'ancien lien signé
  # reste lu jusqu'à son échéance), valable jusqu'à l'échéance du QR d'arrivée ; nil si rien n'est configuré.
  # Pass coupé par l'entité (V2 point 8, coupé par défaut) ou installation interne (Q7) : aucun lien.
  def link_token(visit_visitor)
    return nil unless visit_visitor.tenant.wallet_pass_enabled?
    return nil unless apple_configured? || google_configured? || simulated?

    # « s » : heure de la visite à l'émission (VIS-08, retombée de la fusion du lot C) ; une visite déplacée (modification,
    # recalage du jeu de démonstration) ferme le lien de l'ancien e-mail, remplacé par celui du nouvel e-mail.
    Seuil::SealedToken.generate(:wallet, { "id" => visit_visitor.public_id, "t" => visit_visitor.tenant.public_id, "s" => visit_visitor.visit.scheduled_at.to_i },
                                purpose: LINK_PURPOSE, expires_at: arrival_expiry(visit_visitor))
  end

  # Participation désignée par le lien (sous la portée de son entité), ou nil (signature, échéance, visite annulée,
  # participation annulée : le visiteur s'est désisté d'une visite de groupe, revue secu ca51992 LOW-1 ; visite
  # déplacée depuis l'émission). Le lien n'est pas révocable (sans ligne en base) : c'est l'état relu ici à chaque appel
  # qui ferme le pass.
  def resolve(token)
    data = Seuil::SealedToken.read(:wallet, token, purpose: LINK_PURPOSE)
    return nil unless data.is_a?(Hash)

    tenant = Tenant.active.find_by(public_id: data["t"].to_s)
    return nil if tenant.nil? || !tenant.wallet_pass_enabled? # pass coupé depuis l'envoi : l'ancien lien est refusé (410)

    ActsAsTenant.with_tenant(tenant) do
      visit_visitor = VisitVisitor.includes(visit: :site).find_by(public_id: data["id"].to_s)
      next nil unless visit_visitor && visit_visitor.status != "cancelled" && visit_visitor.visit.status != "cancelled"
      # Lien d'avant cette règle (sans « s ») : admis jusqu'à son échéance ; sinon, seulement pour l'heure de la visite émise.
      visit_visitor if !data.key?("s") || data["s"].to_i == visit_visitor.visit.scheduled_at.to_i
    end
  end

  def arrival_expiry(visit_visitor) = VisitRecurrence.series_ends_at(visit_visitor.visit) + 24.hours

  # Numéro de série stable et opaque : aucune trace de l'identifiant public.
  def serial(visit_visitor)
    OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key("seuil/wallet-serial", 32), visit_visitor.public_id).first(32)
  end

  # Champs communs aux deux pass, dans la langue courante et le fuseau du site.
  def fields(visit_visitor)
    visit = visit_visitor.visit
    color = color(visit_visitor)
    site = visit.site
    { tenant: visit_visitor.tenant.name, site: site.name, address: site.address.presence,
      when: I18n.l(visit.scheduled_at.in_time_zone(site.zone), format: :long).squish,
      starts_at: visit.scheduled_at.in_time_zone(site.zone), expires_at: arrival_expiry(visit_visitor),
      token: QrToken.arrival(visit_visitor, origin: "invitation"), color: color, ink: ColorContrast.ink(color) }
  end

  DEFAULT_COLOR = "#1f4e79"

  # Couleur principale de l'entité (écran Entité, OPT-03) et encre posée dessus (blanc ou noir, celle qui contraste le
  # plus : AA garanti par la validation des couleurs de l'entité, ADR-0027) ; couleur absente ou invalide : bleu par défaut.
  def color(visit_visitor)
    value = visit_visitor.tenant.colors.to_h["primary"].to_s
    value.match?(ColorContrast::HEX) ? value.downcase : DEFAULT_COLOR
  end


  def read_pem(env)
    path = ENV[env].to_s
    path.present? && File.file?(path) ? File.read(path) : nil
  end
end
