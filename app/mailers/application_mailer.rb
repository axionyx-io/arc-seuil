# frozen_string_literal: true

# E-mails d'Arc Seuil : expéditeur configurable (SEUIL_MAIL_FROM), envoi toujours en job (NotificationDeliveryJob),
# contenu minimal (NOT-04) : jamais de photo ni de détail d'un règlement signé.
class ApplicationMailer < ActionMailer::Base
  default from: -> { Seuil.config[:mail_from] }
  layout "mailer"

  helper_method :custom_part, :labelled, :rich_mail_blocks, :rich_mail_body, :rich_mail_partial

  private

  # Tout e-mail personnalisable (G10) passe ici : objet personnalisé de l'entité s'il existe ; corps entièrement
  # personnalisé (éditeur riche, V2 point 15) rendu par la vue rich_mail/body, qui insère les blocs obligatoires de
  # l'e-mail (app/views/<mailer>/blocks/) ; images du corps jointes en ligne (cid:, aucun lien externe, Q7).
  def mail(headers = {}, &block)
    template = "#{mailer_name}.#{action_name}"
    return super unless EmailTemplate::EDITABLE.include?(template) && ActsAsTenant.current_tenant

    unless defined?(@custom_email) && @custom_values
      @custom_email = EmailTemplate.for(template, I18n.locale)
      @custom_values = template_values(template)
      subject = @custom_email&.render_subject(@custom_values)
      headers = headers.merge(subject: subject) if subject.present?
    end
    return super unless @custom_email&.rich? && block.nil?

    @rich_template = template
    attach_rich_images(@custom_email.rich_document)
    super(headers.merge(template_path: "rich_mail", template_name: "body"))
  end

  # Valeurs des données d'un e-mail, limitées à celles de son contexte (une alerte de sécurité n'a pas de nom).
  def template_values(template)
    values = { "tenant.name" => @tenant&.name, "site.name" => @site&.name, "visitor.first_name" => @visitor&.first_name,
               "visitor.name" => @visitor&.full_name || @name, "host.name" => (@visit || @check_in&.visit)&.host_user&.name,
               "date" => @when || @expected_end,
               "recipient.name" => @parcel&.recipient_user&.name }
    values.slice(*EmailTemplate.variables_for(template)).transform_values(&:to_s)
  end

  def rich_mail_blocks = EmailTemplate.blocks_for(@rich_template)

  # Partial d'un bloc obligatoire : app/views/<mailer>/blocks/_<action>_<bloc>.{html,text}.erb.
  def rich_mail_partial(kind)
    mailer, action = @rich_template.split(".", 2)
    "#{mailer}/blocks/#{action}_#{kind}"
  end

  # Corps personnalisé, au format de la vue (:html, :text) ; `blocks` : { bloc => rendu de son partial }.
  def rich_mail_body(format, blocks)
    rendered = blocks.transform_values { |html_or_text| { html: html_or_text, text: html_or_text } }
    @custom_email.render_body(@custom_values, blocks: rendered).fetch(format)
  end

  def attach_rich_images(document)
    resolver = RichTextAsset.resolver
    document.images.each do |image|
      found = resolver.call(image["asset"], image["sha256"])
      next unless found && Digest::SHA256.hexdigest(found[:data]) == image["sha256"]

      name = "#{image['asset']}.#{found[:content_type] == 'image/png' ? 'png' : 'jpg'}"
      attachments.inline[name] = { content: found[:data], mime_type: found[:content_type] }
      attachments[name].content_id = "<#{found[:cid]}>"
    end
  end

  # Textes de l'entité pour ce gabarit et cette langue (ADM-13), sous la portée de l'entité de l'e-mail. Rend l'objet
  # personnalisé, ou le défaut.
  def customize(template, values, default_subject)
    @custom_email = EmailTemplate.for(template, I18n.locale)
    @custom_values = values
    @custom_email&.render_subject(values).presence || default_subject
  end

  # « Libellé : valeur » de la partie texte, séparateur selon la langue : FR « : »
  # précédé d'une espace insécable, DE et EN « : » collé. Une seule clé : mail.label_separator.
  def labelled(label, value) = "#{label}#{I18n.t('mail.label_separator')}#{value}"

  # Introduction ou conclusion personnalisée (:intro, :outro) au format :text ou :html (déjà échappé), ou nil.
  def custom_part(part, format)
    @custom_email&.render_part(part, @custom_values || {})&.fetch(format)&.html_safe # rubocop:disable Rails/OutputSafety
  end
end
