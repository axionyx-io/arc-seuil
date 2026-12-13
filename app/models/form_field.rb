# frozen_string_literal: true

# Champ de formulaire d'un type de visiteur : obligatoire, optionnel ou masqué (ADM-05, RGPD-05).
# Les champs standard (identité) existent pour chaque type ; leur exigence est réglable, sauf le nom de
# famille, toujours obligatoire. Les autres champs sont personnalisés (écran « form » du parcours).
class FormField < ApplicationRecord
  include TenantScoped

  KINDS = %w[text list boolean date].freeze
  REQUIREMENTS = %w[required optional hidden].freeze
  # Civilité (V2-4) en tête : liste fermée, facultative, jamais devinée ; libellés FR/DE/EN.
  SALUTATION_OPTIONS = [ { "value" => "ms", "label_i18n" => { "fr" => "Madame", "de" => "Frau", "en" => "Ms" } },
                         { "value" => "mr", "label_i18n" => { "fr" => "Monsieur", "de" => "Herr", "en" => "Mr" } } ].freeze
  STANDARD = {
    "salutation" => { kind: "list", requirement: "optional", label_i18n: { "fr" => "Civilité", "de" => "Anrede", "en" => "Title" },
                      options: SALUTATION_OPTIONS },
    "first_name" => { kind: "text", requirement: "required", label_i18n: { "fr" => "Prénom", "de" => "Vorname", "en" => "First name" } },
    "last_name" => { kind: "text", requirement: "required", label_i18n: { "fr" => "Nom", "de" => "Nachname", "en" => "Last name" } },
    "company" => { kind: "text", requirement: "optional", label_i18n: { "fr" => "Entreprise", "de" => "Firma", "en" => "Company" } },
    # Fonction (point 2 de la fiche V2) : masquée par défaut, l'administrateur l'active.
    "job_title" => { kind: "text", requirement: "hidden", label_i18n: { "fr" => "Fonction", "de" => "Funktion", "en" => "Job title" } },
    "email" => { kind: "text", requirement: "optional", label_i18n: { "fr" => "E-mail", "de" => "E-Mail", "en" => "Email" } },
    "phone" => { kind: "text", requirement: "hidden", label_i18n: { "fr" => "Téléphone", "de" => "Telefon", "en" => "Phone" } }
  }.freeze
  STANDARD_KEYS = STANDARD.keys.freeze
  ALWAYS_REQUIRED = %w[last_name].freeze
  OPTIONS_MAX = 50

  belongs_to :visitor_type

  validates :key, presence: true, format: { with: /\A[a-z][a-z0-9_]{1,63}\z/ }, uniqueness: { scope: :visitor_type_id }
  validates :label_i18n, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :requirement, inclusion: { in: REQUIREMENTS }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :options, presence: true, if: -> { kind == "list" }
  validate :label_translated
  validate :options_valid
  validate :standard_field_rules

  attr_readonly :key

  scope :visible, -> { where.not(requirement: "hidden") }
  scope :standard, -> { where(key: STANDARD_KEYS) }
  scope :custom, -> { where.not(key: STANDARD_KEYS) }

  def standard?
    STANDARD_KEYS.include?(key)
  end

  def required?
    requirement == "required"
  end

  def hidden?
    requirement == "hidden"
  end

  def label(locale = I18n.locale)
    label_i18n[locale.to_s].presence || label_i18n[I18n.default_locale.to_s]
  end

  # Valeurs autorisées d'une liste : [{ "value" => "…", "label_i18n" => { "fr" => "…" } }].
  def option_values
    Array(options).map { |o| o["value"] }
  end

  def option_label(value, locale = I18n.locale)
    option = Array(options).find { |o| o["value"] == value }
    option && (option.dig("label_i18n", locale.to_s).presence || option.dig("label_i18n", I18n.default_locale.to_s) || value)
  end

  # Réponse lisible (revue vis13_kio12video) : libellé localisé d'une option de liste, Oui/Non pour un booléen.
  def display_value(value, locale = I18n.locale)
    case kind
    when "list" then option_label(value, locale) || value
    when "boolean"
      return I18n.t("app.answer_yes", locale: locale) if value == true
      return I18n.t("app.answer_no", locale: locale) if value == false

      value
    else value
    end
  end

  private

  def label_translated
    return if label_i18n.is_a?(Hash) && label_i18n[I18n.default_locale.to_s].present? &&
              (label_i18n.keys.map(&:to_s) - Tenant::SUPPORTED_LOCALES).empty?

    errors.add(:label_i18n, :invalid)
  end

  def options_valid
    return if options.nil? || (kind != "list" && options.blank?)

    valid = kind == "list" && options.is_a?(Array) && options.size.between?(1, OPTIONS_MAX) &&
            options.all? { |o| o.is_a?(Hash) && o["value"].to_s.match?(/\A[a-z0-9_-]{1,64}\z/) && o["label_i18n"].is_a?(Hash) && o.dig("label_i18n", "fr").present? } &&
            options.map { |o| o["value"] }.uniq.size == options.size
    errors.add(:options, :invalid) unless valid
  end

  def standard_field_rules
    return unless standard?

    errors.add(:kind, :invalid) unless kind == STANDARD.dig(key, :kind)
    # Civilité (V2-4) : liste fermée, jamais d'autre valeur que ms et mr.
    errors.add(:options, :invalid) if key == "salutation" && option_values != SALUTATION_OPTIONS.pluck("value")
    errors.add(:requirement, :invalid) if ALWAYS_REQUIRED.include?(key) && !required?
  end
end
