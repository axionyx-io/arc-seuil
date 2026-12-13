# frozen_string_literal: true

# Réponses d'un visiteur au formulaire de son type (ADM-05), validées côté serveur : champs masqués
# ignorés, champs obligatoires présents, listes limitées aux valeurs prévues, dates ISO, booléens,
# longueurs bornées. `identity` reçoit les champs standard (Visitor), `custom` les champs personnalisés
# (check_ins.data, chiffré). Les messages d'erreur sont traduits dans la langue courante.
class FormAnswers
  TEXT_MAX = 200
  # Bornes des colonnes du profil visiteur (Visitor : 120) : au-delà, 422 traduit plutôt qu'une erreur 500.
  TEXT_MAX_BY_KEY = { "first_name" => 120, "last_name" => 120 }.freeze
  PHONE_FORMAT = %r{\A[+0-9 ().\/-]{4,30}\z}
  TRUE_VALUES = [ true, "true", "1", 1, "yes" ].freeze
  FALSE_VALUES = [ false, "false", "0", 0, "no" ].freeze

  attr_reader :identity, :custom, :errors

  # `screens` limite la validation aux champs des écrans parcourus (identité seule, formulaire seul…).
  # `messages` : portée des textes d'erreur (« app.forms » au back-office et au lien visiteur, « kiosk.forms » à la borne,
  # La borne ne montre aucun texte du back-office).
  def initialize(visitor_type, answers, screens: %w[identity form], messages: "app.forms")
    @messages = messages
    @fields = visitor_type.form_fields.to_a.reject(&:hidden?)
    @fields.select!(&:standard?) unless screens.include?("form")
    @fields.reject!(&:standard?) unless screens.include?("identity")
    @answers = (answers.respond_to?(:to_unsafe_h) ? answers.to_unsafe_h : answers.to_h).stringify_keys
    @identity = {}
    @custom = {}
    @errors = {}
  end

  def valid?
    @errors.clear
    @fields.each { |field| read(field) }
    @errors.empty?
  end

  def messages
    @errors.map { |key, message| "#{label_for(key)} : #{message}" }
  end

  private

  def read(field)
    raw = @answers[field.key]
    value = raw.is_a?(String) ? raw.strip : raw
    if value.blank? && value != false
      @errors[field.key] = I18n.t("#{@messages}.blank") if field.required?
      return
    end

    cast = cast(field, value)
    return if @errors.key?(field.key)

    (field.standard? ? @identity : @custom)[field.key] = cast
  end

  def cast(field, value)
    case field.kind
    when "boolean" then cast_boolean(field, value)
    when "list" then field.option_values.include?(value.to_s) ? value.to_s : invalid(field)
    when "date" then cast_date(field, value)
    else cast_text(field, value.to_s)
    end
  end

  def cast_boolean(field, value)
    return true if TRUE_VALUES.include?(value)
    return false if FALSE_VALUES.include?(value)

    invalid(field)
  end

  def cast_date(field, value)
    Date.iso8601(value.to_s).iso8601
  rescue Date::Error
    invalid(field)
  end

  def cast_text(field, value)
    max = TEXT_MAX_BY_KEY.fetch(field.key, TEXT_MAX)
    return @errors[field.key] = I18n.t("#{@messages}.too_long", count: max) if value.length > max
    return invalid(field) if field.key == "email" && !value.match?(URI::MailTo::EMAIL_REGEXP)
    return invalid(field) if field.key == "phone" && !value.match?(PHONE_FORMAT)

    value
  end

  def invalid(field)
    @errors[field.key] = I18n.t("#{@messages}.invalid")
    nil
  end

  def label_for(key)
    @fields.find { |f| f.key == key }&.label || key
  end
end
