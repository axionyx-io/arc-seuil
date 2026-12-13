# frozen_string_literal: true

module KioskApp
  # Identification au kiosque (V2-2, V2-3, V2-4 ; Axionyx 02/12, vocal 42 : « par adresse e-mail, pas par nom et prénom … il
  # n'y a pas d'autocomplétion »), en deux temps (décisions d'Axionyx de 22h00 et 22h28) :
  # 1. l'adresse e-mail EXACTE, validée par un bouton, jamais pendant la frappe :
  #    - `arrival` (« J'ai un rendez-vous ») : rendez-vous attendus du jour ;
  #    - `departure` (« Je quitte le bâtiment ») : passages ouverts du jour ;
  #    - `returning` (« Je suis déjà venu·e ») : rendez-vous du jour, sinon personnes déjà venues ;
  #    la réponse ne porte que des CANDIDATS : référence scellée (jeton QrToken, origine dans la charge) et étiquette
  #    « Marie C. » ; plusieurs quand l'adresse est partagée (« Qui êtes-vous ? ») ; ni hôte, ni nom complet, ni entreprise ;
  # 2. `confirm` (« C'est bien moi », ou le nom touché dans la liste) : salutation dans chaque langue de l'entité
  #    (VisitorGreeting), puis selon la référence : rendez-vous (hôte, type, jeton d'arrivée), déjà venu·e (jeton
  #    « returning », langue de la fiche) ou départ (jeton de sortie) ; et les faits du lot 14 `facts: { returning:,
  #    policy_due: }`, deux booléens calculés ici (contrat des faits du retour), jamais un identifiant.
  # Inconnu : 404 neutre ; rien n'est écrit ; journal sans l'adresse (kiosk.search, kiosk.returning) ; débit limité par
  # tablette (Rack::Attack « kiosk/identify/device », 10 par minute). TÉLÉPHONE (KIO-14) : la recherche par e-mail y est
  # FERMÉE (garde de sécurité du 27/11, MEDIUM 2 ; décision de 22h28) ; seule la confirmation d'un QR d'invitation y est
  # ouverte. Q4 (risque nommé) : connaître l'e-mail d'un autre suffit ; l'étiquette, la salutation et « Ce n'est pas moi »
  # l'atténuent.
  class IdentificationsController < BaseController
    include TenantScoped

    allow_remote :confirm # KIO-14 : seulement pour le QR de l'invitation (lu par arrivals/lookup)

    def arrival
      candidates = identification.arrival(params[:email])
      Seuil::Audit.record("kiosk.search", subject: current_site, after: { "kind" => "email_arrival", "results" => candidates.size })
      respond_with(candidates)
    end

    def departure
      candidates = identification.departure(params[:email])
      Seuil::Audit.record("kiosk.search", subject: current_site, after: { "kind" => "email_departure", "results" => candidates.size })
      respond_with(candidates)
    end

    def returning
      candidates = identification.returning(params[:email])
      expected_only = chosen_site_tenant&.site_settings&.expected_only
      only_returning = candidates.any? && candidates.none? { |c| c.kind == "appointment" }
      result = if candidates.empty? then "not_found"
      elsif only_returning && expected_only then "expected_only"
      elsif candidates.any? { |c| c.kind == "appointment" } then "appointment"
      else "returning"
      end
      Seuil::Audit.record("kiosk.returning", subject: current_site, after: { "result" => result })
      return render(json: { error: "expected_only" }, status: :forbidden) if result == "expected_only"

      # Point 2 de la fiche V2 : ici seulement, le genre du candidat (« appointment » ou « returning ») accompagne
      # l'étiquette. Une personne seule sans rendez-vous voit sa fiche directement ; un rendez-vous garde « Est-ce bien
      # vous ? » (parcours de l'invitation inchangé). Rien de plus que ce que « J'ai un rendez-vous » dit déjà de la même
      # adresse ; les autres recherches restent « ref » et « label » seuls.
      respond_with(expected_only ? candidates.select { |c| c.kind == "appointment" } : candidates, kind: true)
    end

    def confirm
      ref = params[:ref].to_s
      if QrToken.read(ref, :arrival)
        confirm_arrival(ref)
      elsif Current.kiosk_remote.nil? && QrToken.read(ref, :returning)
        confirm_returning(ref)
      elsif Current.kiosk_remote.nil? && QrToken.read(ref, :departure)
        confirm_departure(ref)
      else
        not_found
      end
    rescue QrToken::Rejected
      not_found
    end

    private

    def identification = KioskIdentification.new(site: current_site, tenant: chosen_tenant)

    def greeting(visitor) = VisitorGreeting.for(visitor, chosen_tenant.locales)

    # Case des rappels SMS (contrat SmsConsent du lot B) : proposée ? déjà acceptée (case pré-cochée « Vous recevez les rappels
    # par SMS ») ? Jamais le numéro. « Déjà venu » : type pas encore choisi, la règle de groupe s'applique à l'arrivée.
    def sms_state(visitor, visitor_type)
      offered = visitor_type ? SmsConsentOffer.reminders?(visitor_type: visitor_type, visitor: visitor) : visitor.persisted? && visitor.phone.present?
      { reminders_offered: offered, reminders_consented: SmsConsent.consented?(visitor) }
    end

    def respond_with(candidates, kind: false)
      return not_found if candidates.empty?

      render json: { candidates: candidates.map { |c| kind ? c.as_json.merge(kind: c.kind) : c.as_json } }
    end

    # Rendez-vous : même validation que l'arrivée (site, entité, statut, créneau). Dispense de signature (faits) : jamais
    # depuis le téléphone pour un jeton qui ne vient pas d'une invitation (QrToken::Payload#dispense_allowed?).
    def confirm_arrival(ref)
      arrival = KioskAnnouncedArrival.new(site: current_site, kiosk: current_kiosk, tenant: chosen_tenant, token: ref).resolve!
      vv = arrival.visit_visitor
      render json: { kind: "appointment", token: ref, greeting: greeting(vv.visitor), host: { name: vv.visit.host_user.name },
                     visitor_type: vv.visit.visitor_type.public_id,
                     # Faits du chemin rejoué sur le parcours servi (V2-14, E4) ; type retiré ou pas encore publié : la
                     # tablette en a besoin pour jouer son parcours (E6).
                     facts: arrival.replay.kiosk_facts,
                     type: KioskConfiguration.new(chosen_site_tenant).unlisted_type(vv.visit.visitor_type),
                     sms: sms_state(vv.visitor, vv.visit.visitor_type) }.compact
    end

    def confirm_returning(ref)
      payload = QrToken.verify!(ref, :returning)
      raise QrToken::Rejected, "tenant" unless payload.tenant_public_id == chosen_tenant.public_id

      visitor = Visitor.listed.find_by(public_id: payload.public_id) or raise QrToken::Rejected, "unknown"
      # Fiche du contact (point 2 de la fiche V2) : jamais en aperçu (ADM-08) ; jamais depuis le téléphone (confirm n'y
      # ouvre que le QR d'une invitation, KIO-14).
      render json: { kind: "returning", token: ref, greeting: greeting(visitor), locale: visitor.locale,
                     facts: { returning: true, policy_due: PolicySigning.pending(chosen_site_tenant, visitor).any? },
                     sms: sms_state(visitor, nil), card: Current.preview? ? nil : ReturningCard.for(visitor) }.compact
    end

    def confirm_departure(ref)
      payload = QrToken.verify!(ref, :departure)
      raise QrToken::Rejected, "tenant" unless payload.tenant_public_id == chosen_tenant.public_id

      check_in = CheckIn.present.includes(:visitor).find_by(public_id: payload.public_id, site_id: current_site.id)
      raise QrToken::Rejected, "unknown" if check_in.nil?

      render json: { kind: "departure", token: ref, greeting: VisitorGreeting.for_check_in(check_in, chosen_tenant.locales) }
    end

    def not_found = render(json: { error: "not_found" }, status: :not_found)
  end
end
