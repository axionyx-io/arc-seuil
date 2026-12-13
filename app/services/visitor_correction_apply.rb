# frozen_string_literal: true

# « Appliquer à la fiche » d'une proposition « Corrections du visiteur » (point 2 de la fiche V2, plan rév. 4, §5 (b) et
# (c), tranché). Tout dans une transaction, sous verrou de la proposition, de la fiche et du passage :
# 1. le passage (check_in), sa participation à la visite (visit_visitors) et ses tâches sont RATTACHÉS ensemble à la fiche
#    montrée SEULEMENT si la borne a créé l'autre fiche pour ce passage ET que rien ne l'y lie (signature, alerte, badge,
#    photo, document, autre passage ; revue B5) ; sinon le passage ne bouge pas, valeurs seules ;
#    passage sur une fiche qui EXISTAIT : ni rattachement, ni nom, e-mail ou téléphone appliqués (jamais A renommé en B) ;
# 2. la fiche reçoit les valeurs NON VIDES proposées (le téléphone seulement si l'utilisateur peut le modifier) ;
# 3. la fiche créée par la borne pour ce passage est retirée si plus rien ne la tient ; sinon les deux restent, celle de la
#    borne marquée « doublon possible » (possible_duplicate_of) ; rien n'est fusionné ;
# 4. un nom ou une entreprise appliqués : liste de surveillance sur l'ANCIENNE et la NOUVELLE identité (voie existante,
#    échec fermé) ;
# 5. la proposition est effacée ; le journal garde les clés, jamais les valeurs.
# Refus clair (Conflict) si rattacher le passage ouvert donnerait deux passages ouverts à la même personne sur le site, ou
# si la fiche montrée est déjà dans cette visite.
class VisitorCorrectionApply
  class Conflict < StandardError; end

  Result = Data.define(:visitor, :fields, :reattached, :duplicate, :email_changed)

  def initialize(correction, phone_allowed:)
    @correction = correction
    @phone_allowed = phone_allowed
  end

  def call
    result = nil
    VisitorCorrection.transaction do
      correction = VisitorCorrection.lock.find(@correction.id)
      contact = Visitor.lock.find(correction.visitor_id)
      check_in = CheckIn.lock.find(correction.check_in_id)
      changes = correction.proposed_changes.slice(*correction.applicable_keys(phone_allowed: @phone_allowed))
      raise Conflict, "nothing_applicable" if changes.empty?

      before = Probe.new(first_name: contact.first_name, last_name: contact.last_name, company: contact.company)
      other = check_in.visitor_id == contact.id ? nil : check_in.visitor
      # Passage sur une autre fiche : déplacé seulement si la borne l'a créée pour ce passage et que rien ne l'y lie.
      movable = other && correction.kiosk_contact_created && !linked?(check_in, other)
      kiosk_contact = movable ? other : nil
      reattach!(check_in, kiosk_contact, contact) if kiosk_contact
      sms_reminders = changes.delete(VisitorCorrection::SMS_REMINDERS).present?
      values = changes.transform_values(&:last).compact_blank
      values["phone"] = e164(values["phone"]) if values.key?("phone")
      phone_changed = values["phone"].present? && values["phone"] != contact.phone
      contact.update!(values.compact)
      # Nouveau numéro : même règle qu'à la fiche du carnet (décisions du 02/12) : l'accord SMS durable tombe.
      SmsConsent.withdraw_durable!(contact, via: "phone_change", subject: contact) if phone_changed && contact.sms_consent_at.present?
      # Rappels demandés à la borne : accord durable posé maintenant, par l'accueil, au seul numéro de la fiche s'il est
      # joignable (sinon rien) ; après un éventuel nouveau numéro, qui est alors celui de l'accord.
      reminders = sms_reminders && SmsConsent.grant!(contact, via: "back_office", subject: contact)
      duplicate = if kiosk_contact then settle_kiosk_contact!(kiosk_contact, contact, true)
      elsif other && correction.kiosk_contact_created then mark_duplicate!(other, contact)
      end
      correction.destroy!
      Seuil::Audit.record("visitor.correction_applied", subject: contact,
                                                        after: { "correction" => correction.public_id,
                                                                 "fields" => changes.keys + (sms_reminders ? [ VisitorCorrection::SMS_REMINDERS ] : []),
                                                                 "sms_reminders" => (reminders ? "granted" : ("not_reachable" if sms_reminders)),
                                                                 "reattached" => kiosk_contact.present?, "duplicate" => duplicate }.compact)
      watchlist!(check_in.reload, contact, before) if (changes.keys & VisitorCorrection::NAME_KEYS).any?
      # Champs réellement écrits sur la fiche (revue N1) : le message de l'accueil les nomme.
      written = changes.keys + (reminders ? [ VisitorCorrection::SMS_REMINDERS ] : [])
      result = Result.new(visitor: contact, fields: written, reattached: kiosk_contact.present?, duplicate: duplicate,
                          email_changed: changes.key?("email"))
    end
    result
  end

  private

  Probe = WatchlistCheck::Probe

  # Numéro tapé à la borne, au format de la fiche (E.164) ; illisible : la fiche garde le sien.
  def e164(raw) = Seuil::Adapters::Sms::PhoneNumber.e164(raw, default_country_code: Seuil.config.dig(:sms_gateway, :default_country_code))

  def reattach!(check_in, kiosk_contact, contact)
    if check_in.left_at.nil? && CheckIn.where(site_id: check_in.site_id, visitor_id: contact.id, left_at: nil).where.not(id: check_in.id).exists?
      raise Conflict, "open_passage"
    end
    raise Conflict, "already_in_visit" if VisitVisitor.exists?(visit_id: check_in.visit_id, visitor_id: contact.id)

    check_in.update!(visitor: contact)
    VisitVisitor.where(visit_id: check_in.visit_id, visitor_id: kiosk_contact.id).find_each { |vv| vv.update!(visitor: contact) }
    Task.where(visit_id: check_in.visit_id, visitor_id: kiosk_contact.id).update_all(visitor_id: contact.id, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  # « removed » : fiche de la borne retirée ; « kept » : gardée (historique), marquée doublon possible.
  def settle_kiosk_contact!(kiosk_contact, contact, created_by_kiosk)
    return mark_duplicate!(kiosk_contact, contact) if !created_by_kiosk || history?(kiosk_contact)

    kiosk_contact.destroy!
    "removed"
  end

  def mark_duplicate!(kiosk_contact, contact)
    kiosk_contact.update!(possible_duplicate_of: contact)
    "kept"
  end

  # Ce qui lie le passage à la fiche créée par la borne (revue B5) : il n'est alors JAMAIS déplacé.
  def linked?(check_in, kiosk_contact)
    Signature.exists?(check_in_id: check_in.id) || Signature.exists?(visitor_id: kiosk_contact.id) ||
      WatchlistAlert.exists?(check_in_id: check_in.id) || WatchlistAlert.exists?(visitor_id: kiosk_contact.id) ||
      Badge.exists?(check_in_id: check_in.id) || check_in.photo.attached? || kiosk_contact.photo.attached? ||
      VisitorDocument.joins(:visit_visitor).exists?(visit_visitors: { visitor_id: kiosk_contact.id }) ||
      CheckIn.where(visitor_id: kiosk_contact.id).where.not(id: check_in.id).exists?
  end

  def history?(visitor)
    CheckIn.exists?(visitor_id: visitor.id) || VisitVisitor.exists?(visitor_id: visitor.id) || Signature.exists?(visitor_id: visitor.id) ||
      Task.exists?(visitor_id: visitor.id) || VisitLink.exists?(visitor_id: visitor.id) || WatchlistAlert.exists?(visitor_id: visitor.id) ||
      VisitorCorrection.exists?(visitor_id: visitor.id) || visitor.photo.attached?
  end

  # Ancienne identité (avant Appliquer) et nouvelle (la fiche) ; alertes sur ce passage, sécurité prévenue par la voie
  # existante ; un nom impossible à comparer fait échouer Appliquer (transaction annulée, rien d'écrit).
  def watchlist!(check_in, contact, before)
    alerts = WatchlistCheck.check(before, visit: check_in.visit, check_in: check_in, trigger: "arrival", matched_on: "card", visitor: contact) +
             WatchlistCheck.check(contact, visit: check_in.visit, check_in: check_in, trigger: "arrival", matched_on: "declared", visitor: contact)
    WatchlistCheck.notify!(alerts)
  end
end
