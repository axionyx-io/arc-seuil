# frozen_string_literal: true

# Charges utiles des QR codes (plan du lot 1 §2.4, ADR-0004/0019) : un seul jeton CHIFFRÉ, Seuil::SealedToken(:qr)
# (28/11 : le jeton signé d'avant laissait lire ses identifiants une fois décodé ; il
# reste lu jusqu'à son échéance), trois finalités. `:arrival` désigne une participation (visit_visitor) : invitation
# (VIS-03), recherche au kiosque (KIO-03) ; `:departure` désigne un passage (check_in) : récapitulatif et e-mail
# (KIO-07), étiquette au lot 2 (REC-07) ; `:employee` désigne le QR personnel d'un collaborateur (employee_qr_codes,
# OPT-02), révocable. Jamais d'identifiant séquentiel ; la charge porte l'entité et sa propre
# échéance pour distinguer les motifs de refus dans l'audit (invalid, expired, purpose).
module QrToken
  PURPOSES = %i[arrival departure employee returning].freeze
  SEARCH_TTL = 15.minutes
  # Noms des origines (voir ORIGINS plus bas), pour les appelants du parcours (E6) ; `origin:` reste obligatoire, sans
  # défaut (spec/models/qr_token_origin_callers_spec.rb).
  INVITATION = "invitation"
  NAME_SEARCH = "name_search"
  EMAIL = "email"
  RETURNING = "returning"

  Rejected = Class.new(StandardError) do
    attr_reader :reason

    def initialize(reason)
      @reason = reason
      super("QR refusé : #{reason}")
    end
  end

  # slot (« s ») : créneau ANNONCÉ par le QR d'arrivée (heure de la visite désignée, en secondes) ; une visite déplacée
  # depuis rend l'ancien QR caduc (VIS-08, Axionyx 28/11 20h06). nil pour les autres finalités et les anciens QR.
  # origin (« o ») : d'où vient le jeton d'identification (décision d'Axionyx 22h28, format commun avec le lot 14), jamais
  # en clair : « invitation » (QR ou lien émis par le serveur à la pré-annonce ou dans l'invitation), « email » (recherche
  # par e-mail exact au kiosque, V2-3), « returning » (« Je suis déjà venu·e », V2-2) ; « name_search » réservé (ancienne
  # recherche par nom, retirée). Depuis le téléphone (KIO-14), seule l'origine « invitation » vaut dispense de signature ;
  # un ancien jeton sans origine (nil) n'en vaut aucune. À la tablette, le comportement 1.0 est inchangé.
  ORIGINS = [ INVITATION, EMAIL, RETURNING, NAME_SEARCH ].freeze
  Payload = Data.define(:purpose, :public_id, :tenant_public_id, :expires_at, :slot, :origin) do
    # Dispense de signature possible avec ce jeton : partout, sauf depuis le téléphone pour une autre origine que l'invitation.
    def dispense_allowed?(remote:) = !remote || origin == "invitation"
  end

  module_function

  # Invitation : jusqu'à la fin prévue de la visite (de la série, VIS-06) + 24 h.
  # origin OBLIGATOIRE (revue de 22h54) : « invitation » pour l'invitation, le rappel et le pass ; « email » au kiosque.
  def arrival(visit_visitor, origin:, expires_at: VisitRecurrence.series_ends_at(visit_visitor.visit) + 24.hours)
    generate(:arrival, visit_visitor.public_id, visit_visitor.tenant, expires_at, slot: visit_visitor.visit.scheduled_at.to_i, origin: origin)
  end

  # Sortie : jusqu'à la fin de la journée du site (KIO-07).
  # Sans origine (carte d'intégration, décision de 23h40) : l'origine ne vaut que pour les jetons d'arrivée et d'identification.
  def departure(check_in, expires_at: check_in.arrived_at.in_time_zone(check_in.site.zone).end_of_day)
    generate(:departure, check_in.public_id, check_in.tenant, expires_at)
  end

  # « Je suis déjà venu·e » (V2-2) : fiche d'une personne retrouvée par son e-mail exact, pour la suite de son parcours
  # au kiosque (15 minutes, jamais affiché en QR).
  def returning(visitor, origin:, expires_at: SEARCH_TTL.from_now)
    raise ArgumentError, "origine « returning » attendue" unless origin == "returning"

    generate(:returning, visitor.public_id, visitor.tenant, expires_at, origin: origin)
  end

  # QR personnel d'un employé (OPT-02) : un an, révocable (la ligne employee_qr_codes est relue à chaque pointage).
  def employee(code, expires_at: code.issued_at + EmployeeQrCode::VALIDITY)
    generate(:employee, code.public_id, code.tenant, expires_at)
  end

  # Jeton d'arrivée : `origin` obligatoire et dans ORIGINS ; jeton « returning » : origine « returning » ; autres
  # finalités : aucune origine (E6, contrôle A × 14 C14-1).
  def generate(purpose, public_id, tenant, expires_at, slot: nil, origin: nil)
    case purpose
    when :arrival
      raise ArgumentError, "origine du jeton d'arrivée absente ou inconnue : #{origin.inspect}" unless ORIGINS.include?(origin)
    when :returning
      raise ArgumentError, "origine du jeton « returning » : #{origin.inspect}" unless origin == "returning"
    else
      raise ArgumentError, "origine réservée aux jetons d'arrivée et d'identification" if origin
    end

    data = { "id" => public_id, "t" => tenant.public_id, "exp" => expires_at.to_i }
    data["s"] = slot if slot
    data["o"] = origin if origin
    Seuil::SealedToken.generate(:qr, data, purpose: purpose)
  end

  # Vérifie la signature pour la finalité attendue ; une charge signée pour l'autre finalité est refusée
  # (« purpose »), une charge échue aussi (« expired »).
  def verify!(token, purpose)
    raise ArgumentError, "finalité inconnue" unless PURPOSES.include?(purpose)

    data = read(token, purpose)
    if data.nil?
      other = (PURPOSES - [ purpose ]).any? { |candidate| read(token, candidate) }
      raise Rejected, other ? "purpose" : "invalid"
    end
    raise Rejected, "invalid" unless data.is_a?(Hash) && data.values_at("id", "t", "exp").all?
    raise Rejected, "expired" if Time.zone.at(data["exp"].to_i).past?

    Payload.new(purpose: purpose, public_id: data["id"], tenant_public_id: data["t"], expires_at: Time.zone.at(data["exp"].to_i),
                slot: data["s"]&.to_i, origin: ORIGINS.include?(data["o"]) ? data["o"] : nil)
  end

  def read(token, purpose) = Seuil::SealedToken.read(:qr, token, purpose: purpose)
end
