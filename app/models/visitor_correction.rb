# frozen_string_literal: true

# Proposition « Corrections du visiteur » (point 2 de la fiche V2) : ce qu'une personne déjà venue a corrigé à la borne
# sur la fiche qui lui a été montrée. Jamais appliquée seule : l'accueil l'applique (VisitorCorrectionApply) ou l'ignore ;
# dans les deux cas la ligne est effacée. Une par passage ; purgée avec lui.
class VisitorCorrection < ApplicationRecord
  include TenantScoped
  include HasPublicId

  # Champs de la fiche montrée que la borne peut proposer de corriger.
  KEYS = %w[salutation first_name last_name company job_title email phone].freeze
  NAME_KEYS = %w[first_name last_name company].freeze
  # Rappels par SMS demandés à la borne par une personne déjà venue (décision sur l'accord SMS) : l'accord durable n'est posé
  # que par « Appliquer », et seulement si le numéro de la fiche est joignable (SmsConsent.grant!).
  SMS_REMINDERS = "sms_reminders"

  belongs_to :visitor
  belongs_to :check_in

  encrypts :proposed_changes
  serialize :proposed_changes, coder: JSON

  validates :check_in_id, uniqueness: true
  validate :known_keys

  # Identité d'une personne : jamais copiée d'une autre fiche existante sur la fiche montrée (revue B5 et N1).
  IDENTITY_KEYS = %w[first_name last_name email phone].freeze

  def keys = proposed_changes.to_h.keys

  # Passage enregistré sur une fiche qui EXISTAIT (la borne a retrouvé une autre personne) : depuis N2
  # aucune proposition n'est rangée sur la fiche montrée ; garde défensive pour une ligne d'avant ce choix.
  def not_applicable_keys
    return [] if check_in.visitor_id == visitor_id || kiosk_contact_created

    keys & IDENTITY_KEYS
  end

  # Revue N1 : chaque ligne dit si « Appliquer » l'écrira, et sinon pourquoi.
  # Raisons : « phone_not_allowed » (téléphone que cet utilisateur ne peut pas modifier), « other_record » (identité
  # d'une autre fiche existante).
  def line_status(key, phone_allowed:)
    return { applicable: false, reason: "other_record" } if not_applicable_keys.include?(key)
    return { applicable: false, reason: "phone_not_allowed" } if key == "phone" && !phone_allowed

    { applicable: true, reason: nil }
  end

  def applicable_keys(phone_allowed:) = keys.select { |key| line_status(key, phone_allowed: phone_allowed)[:applicable] }

  # Comparaison côté serveur, champ par champ, de la fiche montrée et de la saisie BRUTE (jamais la saisie complétée par la
  # fiche) : un champ laissé vide n'est pas une correction ; nom et prénom par normalize_name (accents, casse, grec),
  # e-mail sans casse ni espaces, téléphone par son numéro international, le reste à espaces près.
  # typed : saisie BRUTE des seuls champs montrés sur la fiche (revue H1 : un champ masqué par le type choisi
  # n'est pas validé par FormAnswers) ; une valeur invalide n'est jamais proposée (valid_value?).
  def self.diff(visitor, typed)
    KEYS.each_with_object({}) do |key, changes|
      after = typed[key].to_s.squish
      next if after.empty? || !valid_value?(key, after)

      before = visitor[key].to_s
      changes[key] = [ before.presence, after ] unless same?(key, before, after, visitor.tenant)
    end
  end

  # Même bornes que le formulaire de la borne (FormAnswers) et que la fiche (Visitor) : longueur, civilité connue, nom
  # avec au moins une lettre, e-mail bien formé, numéro lisible.
  def self.valid_value?(key, value)
    return false if value.length > FormAnswers::TEXT_MAX_BY_KEY.fetch(key, FormAnswers::TEXT_MAX)

    case key
    when "salutation" then Visitor::SALUTATIONS.include?(value)
    when "last_name" then Visitor.normalize_name(value).present?
    when "email" then value.match?(URI::MailTo::EMAIL_REGEXP)
    when "phone" then Seuil::Adapters::Sms::PhoneNumber.e164(value, default_country_code: Seuil.config.dig(:sms_gateway, :default_country_code)).present?
    else true
    end
  end

  def self.same?(key, before, after, tenant)
    case key
    when "first_name", "last_name" then Visitor.normalize_name(before) == Visitor.normalize_name(after)
    when "email" then before.strip.downcase == after.downcase
    when "phone"
      code = Seuil.config.dig(:sms_gateway, :default_country_code)
      number = Seuil::Adapters::Sms::PhoneNumber.e164(after, default_country_code: code)
      number.present? ? number == before : after.gsub(/\D/, "") == before.gsub(/\D/, "")
    else before.squish == after
    end
  end

  private

  def known_keys
    errors.add(:proposed_changes, :invalid) if keys.empty? || (keys - KEYS - [ SMS_REMINDERS ]).any?
  end
end
