# frozen_string_literal: true

# Textes d'un e-mail sortant pour une entité et une langue (ADM-13) : objet, introduction et conclusion en Markdown
# restreint (SafeMarkdown), variables en liste blanche ({{visitor.name}}…), pièces jointes facultatives de
# l'invitation. Les valeurs des variables sont insérées APRÈS le rendu et échappées : un nom de visiteur ne peut ni
# ajouter un lien ni du balisage. NOT-04 reste vérifié sur le rendu personnalisé (all_templates_minimal_content_spec).
class EmailTemplate < ApplicationRecord
  include TenantScoped

  # Gabarits personnalisables (V2 point 15, G10) : TOUS les e-mails envoyés par Arc Seuil (Notifier::MAILERS), sauf la
  # copie d'un SMS de démonstration. Les alertes d'exploitation et de sécurité le deviennent aussi, mais leur fait et
  # leur action restent un bloc obligatoire non modifiable (`notice`), et l'alerte de liste de surveillance ne connaît
  # aucune donnée de personne (contexte email.security_mailer.watchlist_alert).
  NOT_EDITABLE = { "demo_sms_mailer.sms" => "copie par e-mail d'un SMS de démonstration (instance de démonstration seulement)" }.freeze
  EDITABLE = Notifier::MAILERS.flat_map { |mailer, actions| actions.map { |action| "#{mailer.underscore}.#{action}" } }
                              .reject { |template| NOT_EDITABLE.key?(template) }.freeze
  VARIABLES = %w[visitor.first_name visitor.name host.name site.name tenant.name date].freeze
  PLACEHOLDER = /\{\{\s*([a-z_.]+)\s*\}\}/
  TEXT_MAX = 2000

  validates :template, inclusion: { in: EDITABLE }
  validates :locale, inclusion: { in: Tenant::SUPPORTED_LOCALES }, uniqueness: { scope: %i[tenant_id template] }
  validates :subject, length: { maximum: 150 }, format: { without: /[\r\n]/ }
  validates :intro, :outro, length: { maximum: TEXT_MAX }
  validate :known_variables
  validate :body_valid, if: :rich?
  before_validation { @body_refused, @body_messages, @body_code, @subject_messages = false, [], nil, [] }

  def self.for(template, locale)
    find_by(template: template, locale: locale.to_s)
  end

  def self.context(template) = "email.#{template}"
  def self.variables_for(template) = RichText::Schema.context_variables(context(template)) || []
  def self.blocks_for(template) = RichText::Schema.required_smart_blocks(template)

  # Corps proposé à l'ouverture de l'éditeur, identique à l'e-mail par défaut : salutation, blocs obligatoires dans
  # l'ordre du modèle, introduction et conclusion personnalisées existantes converties (P6).
  def self.default_doc(template, locale, intro: nil, outro: nil)
    I18n.with_locale(locale) do
      content = [ greeting_paragraph(template) ].compact
      content.concat(converted(intro, template))
      blocks_for(template).each { |kind| content << { "type" => "smartBlock", "attrs" => { "kind" => kind } } }
      content.concat(converted(outro, template))
      RichText::Document.parse({ "type" => "doc", "content" => content }, profile: :email, context: context(template))
    end
  end

  GREETINGS = { "host_mailer" => [ "host_mailer.visitor_arrived.greeting", nil ], "parcel_mailer" => [ "parcel_mailer.greeting", "recipient.name" ] }.freeze

  def self.greeting_paragraph(template)
    mailer, action = template.split(".", 2)
    key, variable = GREETINGS.fetch(mailer) { [ "#{template}.greeting", mailer == "visitor_mailer" ? "visitor.name" : nil ] }
    return nil unless I18n.exists?(key)

    marker = "\u0000"
    parts = I18n.t(key, name: marker).split(marker, -1)
    inline = parts.each_with_index.flat_map do |text, i|
      [ (text.present? ? { "type" => "text", "text" => text } : nil),
        (variable && i < parts.size - 1 ? { "type" => "variable", "attrs" => { "key" => variable } } : nil) ].compact
    end
    action && inline.any? ? { "type" => "paragraph", "content" => inline } : nil
  end

  def self.converted(markdown, template)
    return [] if markdown.blank?

    RichText::MarkdownImporter.from_markdown(markdown, profile: :email, context: context(template)).to_h["content"]
  end

  def rich? = body_doc.present?

  def rich_document = RichText::Document.parse(body_doc, profile: :email, context: self.class.context(template))

  # Corps personnalisé rendu : { html:, text: }. `blocks` : { bloc => { html:, text: } } rendus par le mailer.
  def render_body(values, blocks:, assets: RichTextAsset.resolver)
    document = rich_document
    { html: RichText::EmailRenderer.render(document, values: values, assets: assets, smart_blocks: blocks.transform_values { |b| b[:html] }),
      text: RichText::TextRenderer.render(document, values: values, smart_blocks: blocks.transform_values { |b| b[:text] }) }
  end

  # Objet personnalisé (texte brut, variables remplacées), ou nil.
  def render_subject(values)
    return nil if subject.blank?

    substitute(subject, values) { |value| value.to_s.squish }.first(150)
  end

  # { text:, html: } d'une partie (:intro ou :outro), ou nil si vide.
  def render_part(part, values)
    source = public_send(part)
    return nil if source.blank?

    # Partie texte : Markdown rendu en texte brut, jamais ses astérisques.
    { text: substitute(SafeMarkdown.to_text(source), values, &:to_s),
      html: substitute(SafeMarkdown.to_html(source), values) { |value| ERB::Util.html_escape(value.to_s) } }
  end

  # Vrai si la dernière validation a refusé le CORPS : l'écran marque l'éditeur et y amène (regeste ba07fed1,
  # relecture2 18:17Z : message nommé mais champ non marqué).
  def body_refused? = !!@body_refused

  # Champs refusés par la dernière validation, chacun avec SES phrases (lot après livraison 09/12 : l'objet refusé est
  # marqué et amené comme le corps ; revue eb-m1 de ee4c52fa : objet et corps refusés ensemble, chaque phrase va à son
  # champ). Le code « too_long » du corps dit à l'écran de ramener le curseur au début (gt-m2).
  def refused_fields
    subject_messages = errors.full_messages_for(:subject) + Array(@subject_messages)
    [
      ({ field: "subject", messages: subject_messages } if subject_messages.any?),
      ({ field: "body", messages: Array(@body_messages), code: @body_code } if @body_refused)
    ].compact
  end

  private

  def substitute(source, values)
    allowed = self.class.variables_for(template) # données propres à cet e-mail (G10 : destinataire d'un colis…)
    source.gsub(PLACEHOLDER) { allowed.include?(Regexp.last_match(1)) ? yield(values[Regexp.last_match(1)]) : "" }
  end

  # Corps riche : schéma e-mail, données du seul contexte de cet e-mail, chaque bloc obligatoire présent une fois et
  # aucun bloc d'un autre e-mail (un bloc absent ferait partir un e-mail sans son QR, son lien ou le fait signalé).
  def body_valid
    document = rich_document
    required = self.class.blocks_for(template)
    present = document.smart_blocks
    missing = required - present
    foreign = present.uniq - required
    doubled = present.tally.select { |_, n| n > 1 }.keys
    body_error(I18n.t("app.email_templates.missing_blocks", list: missing.map { |k| I18n.t("app.email_templates.blocks.#{k}") }.join(", "))) if missing.any?
    body_error(I18n.t("app.email_templates.foreign_blocks")) if foreign.any? || doubled.any?
  rescue RichText::Document::Invalid => e
    @body_code = "too_long" if e.errors.any? { |key| key.split(":").first == "rich_text.too_long" }
    e.errors.each { |key| body_error(rich_error_message(key, e.info)) }
  end

  def body_error(message)
    @body_refused = true
    @body_messages << message
    errors.add(:base, :invalid, message: message)
  end

  # Refus trop long dit comme sur les autres écrans (démo 272f0f55, relecture2 17h53) : champ, langue, nombre de
  # caractères et limite ; les autres refus gardent leur phrase.
  def rich_error_message(key, info)
    code = key.split(":").first.delete_prefix("rich_text.")
    return I18n.t("app.admin.rich_text_errors.#{code}", default: key) unless code == "too_long" && info[:count] && info[:max]

    I18n.t("app.admin.rich_text_errors.too_long_counted",
           locale_code: "#{I18n.t('app.email_templates.body_label')} (#{locale.to_s.upcase})",
           count: ActiveSupport::NumberHelper.number_to_delimited(info[:count], locale: I18n.locale),
           max: ActiveSupport::NumberHelper.number_to_delimited(info[:max], locale: I18n.locale))
  end

  # Données inconnues : celles de l'OBJET sont dites à l'objet (lot après livraison 09/12 : « {{x}} » tapé dans l'objet
  # est un refus atteint au geste), celles de l'introduction et de la conclusion en bas, comme avant.
  def known_variables
    allowed = template.present? ? self.class.variables_for(template) : VARIABLES
    in_subject = subject.to_s.scan(PLACEHOLDER).flatten - allowed
    in_texts = [ intro, outro ].compact.join(" ").scan(PLACEHOLDER).flatten - allowed
    [ [ in_subject, @subject_messages ], [ in_texts - in_subject, nil ] ].each do |unknown, bucket|
      next if unknown.empty?

      message = I18n.t("app.email_templates.unknown_variables", list: unknown.uniq.join(", "))
      bucket&.push(message)
      errors.add(:base, :invalid, message: message)
    end
  end
end
