# frozen_string_literal: true

# Exigences couvertes : V2 point 15 (éditeur type Word pour TOUS les textes, e-mails compris, A1), G10 (les 22 e-mails
# envoyés par Arc Seuil sont éditables ; exclusions listées avec leur raison), Qc (corps complet avec blocs obligatoires),
# NOT-04 (contenu minimal conservé : les blocs obligatoires sont ceux de l'e-mail par défaut).
require "rails_helper"

RSpec.describe "E-mails : les 22 e-mails d'Arc Seuil sont éditables (G10)", :roles do
  include_context "with every e-mail template"

  # Compte indépendant de Notifier::MAILERS : chaque action de chaque mailer de app/mailers.
  def sent_by_code
    Rails.root.glob("app/mailers/*_mailer.rb").each { |file| require_dependency file.to_s }
    ApplicationMailer.descendants.flat_map { |mailer| mailer.action_methods.map { |action| "#{mailer.name.underscore}.#{action}" } }.sort
  end

  it "compte les e-mails envoyés par le code et échoue si un seul n'est pas éditable" do
    sent = sent_by_code
    expect(sent.size).to eq(23)
    expect(sent - EmailTemplate::EDITABLE).to eq(EmailTemplate::NOT_EDITABLE.keys)
    expect(EmailTemplate::EDITABLE.size).to eq(22)
    expect(EmailTemplate::NOT_EDITABLE.values).to all(be_present) # chaque exclusion dit pourquoi
  end

  it "donne à chaque e-mail éditable son contexte de données et ses blocs obligatoires, tous rendus par un partial" do
    EmailTemplate::EDITABLE.each do |template|
      expect(EmailTemplate.variables_for(template)).to include("tenant.name"), template
      blocks = EmailTemplate.blocks_for(template)
      expect(blocks).not_to be_empty, template
      mailer, action = template.split(".")
      blocks.each do |kind|
        %w[html text].each do |format|
          expect(Rails.root.join("app/views/#{mailer}/blocks/_#{action}_#{kind}.#{format}.erb")).to exist
        end
      end
    end
  end

  it "l'alerte de liste de surveillance n'offre aucune donnée de personne" do
    expect(EmailTemplate.variables_for("security_mailer.watchlist_alert")).to eq([ "tenant.name" ])
  end

  it "rend chaque e-mail avec un corps entièrement personnalisé : texte de l'entité, blocs obligatoires intacts (FR/DE/EN)" do
    failures = NOT04_TEMPLATE_BUILDERS.except("DemoSmsMailer#sms").flat_map do |name, (params, _types)|
      mailer, action = name.split("#")
      template = "#{mailer.underscore}.#{action}"
      %w[fr de en].filter_map do |locale|
        default = with_tenant(acme) { I18n.with_locale(locale) { mailer.constantize.with(params.call(self)).public_send(action).message } }
        with_tenant(acme) do
          doc = EmailTemplate.default_doc(template, locale).to_h.deep_dup
          doc["content"].unshift({ "type" => "heading", "attrs" => { "level" => 1 }, "content" => [ { "type" => "text", "text" => "Zibeline #{locale}" } ] })
          EmailTemplate.create!(template: template, locale: locale, body_doc: doc)
        end
        custom = with_tenant(acme) { I18n.with_locale(locale) { mailer.constantize.with(params.call(self)).public_send(action).message } }
        html = custom.html_part.decoded
        text = custom.text_part.decoded
        # Chaque ligne de contenu de l'e-mail par défaut (salutation et signature comprises) se retrouve telle quelle.
        # Les liens signés changent à chaque rendu : comparés sans leur jeton.
        unsign = ->(str) { str.gsub(%r{(https?://\S+?)(?:[?/][^\s/?]*[._=-][^\s/?]{20,})+}, '\1…') }
        missing = unsign.call(default.text_part.decoded).lines.map(&:strip).reject(&:blank?).reject { |line| unsign.call(text).include?(line) }
        problems = []
        problems << "titre de l'entité absent" unless html.include?("Zibeline #{locale}") && text.include?("Zibeline #{locale}")
        problems << "lignes perdues : #{missing.first(3)}" if missing.any?
        problems << "pièces jointes changées" unless custom.attachments.map(&:mime_type).sort == default.attachments.map(&:mime_type).sort
        "#{name} (#{locale}) : #{problems.join(' ; ')}" if problems.any?
      end
    end
    expect(failures).to eq([])
  end

  # Contrôle G10 du 02/12 (2) et (4) : l'introduction et la conclusion saisies arrivent dans les 22 e-mails, avec les
  # données propres à chaque e-mail (le destinataire d'un colis n'est jamais remplacé par du vide).
  it "envoie l'introduction et la conclusion de l'entité dans chacun des 22 e-mails, données comprises (FR/DE/EN)" do
    failures = NOT04_TEMPLATE_BUILDERS.except("DemoSmsMailer#sms").flat_map do |name, (params, _types)|
      mailer, action = name.split("#")
      template = "#{mailer.underscore}.#{action}"
      variables = EmailTemplate.variables_for(template)
      %w[fr de en].filter_map do |locale|
        with_tenant(acme) do
          EmailTemplate.where(template: template, locale: locale).delete_all
          EmailTemplate.create!(template: template, locale: locale, intro: "Intro-#{locale} " + variables.map { |v| "[{{#{v}}}]" }.join,
                                outro: "Outro-#{locale}")
        end
        mail = with_tenant(acme) { I18n.with_locale(locale) { mailer.constantize.with(params.call(self)).public_send(action).message } }
        problems = []
        [ mail.html_part.decoded, mail.text_part.decoded ].each_with_index do |part, i|
          format = i.zero? ? "html" : "texte"
          problems << "#{format} : intro absente" unless part.include?("Intro-#{locale}")
          problems << "#{format} : conclusion absente" unless part.include?("Outro-#{locale}")
          problems << "#{format} : donnée vide #{part[/\[\]/]}" if part.include?("[]")
        end
        "#{name} (#{locale}) : #{problems.join(' ; ')}" if problems.any?
      end
    end
    expect(failures).to eq([])
  end

  it "refuse un corps sans un de ses blocs obligatoires, ou avec le bloc d'un autre e-mail" do
    with_tenant(acme) do
      doc = EmailTemplate.default_doc("visitor_mailer.invitation", "fr").to_h.deep_dup
      doc["content"].reject! { |node| node.dig("attrs", "kind") == "arrival_qr" }
      record = EmailTemplate.new(template: "visitor_mailer.invitation", locale: "fr", body_doc: doc)
      expect(record).not_to be_valid
      expect(record.errors.full_messages.join).to include(I18n.t("app.email_templates.blocks.arrival_qr", locale: :fr))

      alert = EmailTemplate.default_doc("security_mailer.watchlist_alert", "fr").to_h.deep_dup
      alert["content"] << { "type" => "smartBlock", "attrs" => { "kind" => "arrival_qr" } }
      expect(EmailTemplate.new(template: "security_mailer.watchlist_alert", locale: "fr", body_doc: alert)).not_to be_valid

      visitor_name = EmailTemplate.default_doc("security_mailer.watchlist_alert", "fr").to_h.deep_dup
      visitor_name["content"] << { "type" => "paragraph", "content" => [ { "type" => "variable", "attrs" => { "key" => "visitor.name" } } ] }
      expect(EmailTemplate.new(template: "security_mailer.watchlist_alert", locale: "fr", body_doc: visitor_name)).not_to be_valid
    end
  end
end
