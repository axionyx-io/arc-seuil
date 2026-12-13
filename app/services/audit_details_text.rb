# frozen_string_literal: true

# Texte d'un évènement du journal, ÉCRIT COMME L'ÉCRAN (app/frontend/app/views/AuditLog.vue) pour l'export CSV (cadre
# d'Axionyx du 28/11 : « écran ET export ») : avant et après en « champ : valeur », valeurs codées, champs, acteurs
# techniques et gabarits nommés, dates au format de la langue, identifiants internes omis, jamais de JSON brut.
# Source unique des libellés : les locales de l'écran (app/frontend/locales/<langue>.json, clés app.audit et
# app.notifications.templates) ; règles partagées : app/frontend/app/audit_rules.json.
class AuditDetailsText
  ROOT = Rails.root.join("app/frontend")
  INTERNAL_ID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
  MONTHS = {
    "fr" => %w[janv. févr. mars avr. mai juin juil. août sept. oct. nov. déc.],
    "de" => %w[Jan. Feb. März Apr. Mai Juni Juli Aug. Sept. Okt. Nov. Dez.],
    "en" => %w[Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec]
  }.freeze
  DAY = { "fr" => "%<d>d %<m>s %<y>d", "de" => "%<d>d. %<m>s %<y>d", "en" => "%<d>d %<m>s %<y>d" }.freeze
  STAMP = { "fr" => "%d/%m/%Y %H:%M:%S", "de" => "%d.%m.%Y %H:%M:%S", "en" => "%d/%m/%Y %H:%M:%S" }.freeze

  def self.messages(locale)
    @messages ||= {}
    @messages[locale] ||= JSON.parse(ROOT.join("locales/#{locale}.json").read)
  end

  def self.rules = @rules ||= JSON.parse(ROOT.join("app/audit_rules.json").read)

  attr_reader :locale

  def initialize(locale, zone:, site_names: {}, visitor_type_names: {})
    @locale = MONTHS.key?(locale.to_s) ? locale.to_s : "fr"
    app = self.class.messages(@locale).fetch("app")
    @audit = app.fetch("audit")
    @templates = app.dig("notifications", "templates") || {}
    @permissions = app["permissions"] || {}
    @webhook_events = app.dig("webhooks", "event_names") || {}
    @zone = zone
    @site_names = site_names
    @visitor_type_names = visitor_type_names
  end

  def stamp(time) = time.in_time_zone(@zone).strftime(STAMP.fetch(locale))

  # Acteur : compte tel quel ; borne « Borne » ; acteur technique nommé ; sans acteur « Système ».
  def actor(label)
    return @audit.dig("actors", "system") if label.blank?
    return @audit["kiosk_actor"] if label.start_with?("kiosk:")

    @audit.dig("actors", label) || label
  end

  # « champ : valeur · … » d'un côté (avant ou après), comme details() de l'écran.
  # value_names : clés propres à l'entité nommées par le serveur (App::AuditEventsController#value_names), par champ.
  def details(value, key_labels = {}, value_names = {})
    @value_names = value_names || {}
    return "" unless value.is_a?(Hash) && value.any?

    value.filter_map do |key, item|
      item = item.reject { |field| value.key?(field.to_s) } if key == "fields" && item.is_a?(Array)
      next if internal_keys.include?(key) || hidden?(item) || (item.is_a?(Array) && item.empty?)

      named = %w[key from].include?(key) && item.is_a?(String) ? key_labels[item] : nil
      "#{field_label(key)}#{separator}#{named || value_text(item, key, key_labels)}"
    end.join(" · ")
  end

  private

  def separator = @audit["field_separator"] || " : "
  def internal_keys = self.class.rules["internal_keys"]

  def field_label(key)
    @audit.dig("fields", key.to_s) || key.to_s.tr("_", " ").strip.capitalize
  end

  def site_name(value) = value.is_a?(String) ? @site_names[value] : nil

  def hidden?(value)
    return value.match?(INTERNAL_ID) && site_name(value).nil? if value.is_a?(String)
    return value.any? && value.all? { |item| hidden?(item) } if value.is_a?(Array)

    false
  end

  def yes_no(flag) = @audit[flag ? "value_yes" : "value_no"]

  def value_text(value, key = "", key_labels = {})
    return yes_no(value) if [ true, false ].include?(value)
    return yes_no(value == 1) if self.class.rules["boolean_keys"].include?(key) && [ 0, 1 ].include?(value)
    return site_name(value) if site_name(value)
    return @visitor_type_names[value] if key == "visitor_type" && @visitor_type_names[value]
    # Groupe de l'annuaire : son nom (premier RDN), jamais le DN LDAP brut, comme l'écran (groupName) ; G5 finale 22h49.
    return LdapDn.group_name(value) if key == "group" && value.is_a?(String)
    return @value_names.dig(key, value.to_s) if (value.is_a?(String) || value.is_a?(Integer)) && @value_names&.dig(key, value.to_s)
    return "—" if value.nil? || value == ""
    return array_text(value, key) if value.is_a?(Array)
    return hash_text(value, key_labels, key) if value.is_a?(Hash)

    scalar_text(value.to_s, key)
  end

  def array_text(value, key)
    return value.size.to_s if key == "tenants"
    return value.map { |item| field_label(item) }.join(", ") if key == "fields"

    # Élément d'un tableau : résolu par la clé du tableau (« Permissions : Gérer les rôles »), comme l'écran.
    value.reject { |item| hidden?(item) }.map { |item| value_text(item, key) }.join(", ")
  end

  def hash_text(value, key_labels, key = "")
    return "—" if value.empty?
    return "#{value_text(value['from'], key)} → #{value_text(value['to'], key)}" if value.size == 2 && value.key?("from") && value.key?("to")

    value.reject { |_, item| hidden?(item) }.map do |k, item|
      "#{key_labels[k] || field_label(k)}#{separator}#{value_text(item, k, key_labels)}"
    end.join(", ")
  end

  def scalar_text(text, key)
    return @audit.dig("scope_values", text) if key == "scope" && @audit.dig("scope_values", text)
    return @audit.dig("values", key, text) if @audit.dig("values", key, text)
    return @audit["technical_error"] if %w[reason error].include?(key) && text.match?(/\A[A-Z][A-Za-z]+\z/)
    # Statut HTTP construit (« http_502 », « failed_http_401 ») : « Erreur HTTP 502 », jamais le code.
    return @audit["http_error"].gsub("{status}", Regexp.last_match(1)) if text =~ /\A(?:failed_)?http_(\d{3})\z/
    return stamp(Time.iso8601(text)) if text.match?(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/)
    return day(Date.iso8601(text)) if text.match?(/\A\d{4}-\d{2}-\d{2}\z/)
    return @templates[text.sub(".", "_")] if text.match?(/\A[a-z_]+\.[a-z_]+\z/) && @templates[text.sub(".", "_")]
    # Permission (« roles.manage ») et évènement de webhook (« visit.created ») : leurs libellés des écrans Rôles et Webhooks.
    if text.match?(/\A[a-z_]+\.[a-z_]+\z/)
      code = text.tr(".", "_")
      return @permissions[code] if @permissions[code]
      return @webhook_events[code] if @webhook_events[code]
    end

    self.class.rules["protocols"][text] || text
  rescue ArgumentError
    text
  end

  def day(date) = format(DAY.fetch(locale), d: date.day, m: MONTHS.fetch(locale)[date.month - 1], y: date.year)
end
