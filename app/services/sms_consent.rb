# frozen_string_literal: true

# Accord SMS DURABLE d'un contact (rappels des visites suivantes, exercices), décisions d'Axionyx du 02/12 (21h33, puis
# 21h03 du contrôle du lot B) : accord PAR USAGE, lu AU MOMENT DE L'ENVOI, jamais recopié dans une visite, retiré partout
# par un geste EXPLICITE et journalisé (visit.sms_consent, sans numéro). Sous la portée de l'entité du contact.
#
# Contrat des écrans de la tablette (arrivée sans rendez-vous, pré-annoncée, « déjà venu ») : paramètre `sms_reminders`
#   - absent : rien ne change (case non montrée, ou montrée et pas touchée) ;
#   - « true » : accord donné (case cochée) pour le numéro saisi, sinon celui du contact ;
#   - « false » : RETRAIT (seulement si la personne a décoché une case PRÉ-COCHÉE parce qu'elle avait déjà donné son accord).
# L'état à montrer vient de `KioskApp::ArrivalsController#lookup` : `sms_reminders_offered`, `sms_reminders_consented`
# (jamais le numéro).
module SmsConsent
  module_function

  # Applique le choix fait à la tablette (`value` : true, false ou nil). `phone` : numéro saisi à cette arrivée, s'il y en
  # a un. Rend true si quelque chose a changé.
  def apply_kiosk!(visitor:, visitor_type:, value:, subject:, phone: nil)
    return false if value.nil? || !SmsConsentOffer.reminders?(visitor_type: visitor_type, visitor: visitor)

    value ? grant!(visitor, via: "kiosk", subject: subject, phone: phone) : withdraw!(visitor, via: "kiosk", subject: subject)
  end

  # Accord durable, seulement pour le numéro de la FICHE contact (décision d'Axionyx 22h16, SMS-B2) : la borne ne modifie
  # JAMAIS ce numéro (le contact est retrouvé par nom + e-mail ou nom + entreprise : un tiers détournerait sinon rappels et
  # SMS d'évacuation). Numéro tapé différent : aucun accord durable ; le numéro tapé reste sur la visite (SMS Wi-Fi de
  # cette visite). Changer le numéro d'un contact = back-office.
  def grant!(visitor, via:, subject:, phone: nil)
    tenant = ActsAsTenant.current_tenant
    on_file = Seuil::Adapters::Sms::PhoneNumber.sendable(visitor.phone, tenant)
    return false if on_file.nil?
    return false if phone.present? && Seuil::Adapters::Sms::PhoneNumber.sendable(phone, tenant) != on_file

    # Écriture et journal en une transaction (règle du 02/12) : journal en échec, rien n'est enregistré.
    Visitor.transaction do
      visitor.update!(sms_consent_at: Time.current, sms_consent_withdrawn_at: nil)
      Seuil::Audit.record("visit.sms_consent", subject: subject, after: { "consent" => true, "via" => via, "scope" => "reminders" })
    end
    true
  end

  # Retrait du seul accord DURABLE (le numéro de la fiche change : un nouvel accord est requis, décision 23h44) ; les accords
  # de visite, qui portent leur propre numéro, restent. Journalisé dans la transaction de l'appelant.
  def withdraw_durable!(visitor, via:, subject:)
    Visitor.transaction do
      visitor.update!(sms_consent_at: nil, sms_consent_withdrawn_at: Time.current)
      Seuil::Audit.record("visit.sms_consent", subject: subject, after: { "consent" => false, "via" => via })
    end
  end

  # Retrait : plus aucun SMS pour ce contact, ni rappel ni exercice ni Wi-Fi, y compris pour les visites DÉJÀ créées (les
  # accords de ses participations encore attendues sont retirés aussi : contrôle du code, SMS-B1). Rien à retirer : rien
  # n'est écrit.
  def withdraw!(visitor, via:, subject:, audit: true)
    # Visites attendues ET en cours (présent sur le site : plus d'exercice, SMS-M4) ; une vraie évacuation ne lit aucun
    # accord et part toujours au numéro de la visite (sécurité des personnes, décision 22h16).
    upcoming = VisitVisitor.where(visitor_id: visitor.id, status: %w[expected arrived]).where("sms_opt_in = TRUE OR sms_wifi_consent = TRUE")
    return false if visitor.sms_consent_at.nil? && !upcoming.exists?

    Visitor.transaction do
      visitor.update!(sms_consent_at: nil, sms_consent_withdrawn_at: Time.current)
      upcoming.update_all(sms_opt_in: false, sms_wifi_consent: false, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      Seuil::Audit.record("visit.sms_consent", subject: subject, after: { "consent" => false, "via" => via }) if audit
    end
    true
  end

  # Le contact reçoit-il aujourd'hui des rappels par SMS (accord durable) ? Pour pré-cocher la case, jamais le numéro.
  def consented?(visitor) = visitor&.sms_consent_at.present?

  # Un accord SMS est-il actif pour ce contact, durable OU d'une visite attendue ou en cours (bouton de retrait de la fiche
  # contact, m-e) ?
  def active?(visitor)
    consented?(visitor) || VisitVisitor.where(visitor_id: visitor.id, status: %w[expected arrived]).where("sms_opt_in = TRUE OR sms_wifi_consent = TRUE").exists?
  end

  # État des accords SMS d'une liste de contacts pour le carnet, en une requête (libellé exact de chaque usage) :
  # { visitor_id => { reminders_at:, withdrawn_at:, visits: [ { date:, scope: "wifi" | "visit" } ] } } ; visites attendues
  # ou en cours seulement (un accord de visite passée n'a plus rien à retirer).
  def summaries(visitors)
    rows = VisitVisitor.joins(:visit).where(visitor_id: visitors.map(&:id), status: %w[expected arrived])
                       .where("visit_visitors.sms_opt_in = TRUE OR visit_visitors.sms_wifi_consent = TRUE")
                       .pluck(:visitor_id, "visits.scheduled_at", :sms_opt_in).group_by(&:first)
    visitors.to_h do |visitor|
      visits = rows.fetch(visitor.id, []).sort_by { |row| row[1] }.map { |_, at, link| { date: at.iso8601, scope: link ? "visit" : "wifi" } }
      [ visitor.id, { reminders_at: visitor.sms_consent_at&.iso8601, withdrawn_at: visitor.sms_consent_withdrawn_at&.iso8601, visits: visits } ]
    end
  end

  # Les mêmes, pour une liste de contacts (carnet), en une requête.
  def active_visitor_ids(visitors)
    durable = visitors.select { |visitor| consented?(visitor) }.map(&:id)
    others = visitors.map(&:id) - durable
    return durable.to_set if others.empty?

    (durable + VisitVisitor.where(visitor_id: others, status: %w[expected arrived])
                           .where("sms_opt_in = TRUE OR sms_wifi_consent = TRUE").distinct.pluck(:visitor_id)).to_set
  end

  # Numéro d'une VISITE (participation), masqué en partie, et sa source : « kiosk » (saisi à
  # la borne) ou « link » (donné par le lien « Choisir les SMS ») ; nil sans numéro. Jamais en clair à l'écran.
  def visit_phone(participation)
    number = participation&.sms_phone.presence
    return nil if number.nil?

    codes = Seuil::Adapters::Sms::PhoneNumber.allowed_codes(participation.tenant)
    source = participation.sms_phone_source.presence || (participation.sms_opt_in ? "link" : "kiosk") # b1 : source gardée
    { masked: Seuil::Adapters::Sms::PhoneNumber.masked(number, codes), source: source }
  end

  # Masqué en partie ; un numéro non E.164 (saisie ancienne) reste masqué, jamais pris pour une absence (b2).
  def masked(number, tenant)
    return nil if number.blank?

    Seuil::Adapters::Sms::PhoneNumber.masked(number, Seuil::Adapters::Sms::PhoneNumber.allowed_codes(tenant)) ||
      "•• #{number.to_s.gsub(/\D/, '').last(2)}"
  end

  # Valeur de la case reçue d'un écran : seuls « true » et « false » comptent ; absente, vide ou autre : rien ne change (m-d).
  def param(value)
    case value.to_s
    when "true" then true
    when "false" then false
    end
  end
end
