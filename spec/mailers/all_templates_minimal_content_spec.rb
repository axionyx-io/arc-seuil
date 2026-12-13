# frozen_string_literal: true

require "rails_helper"

# NOT-04 transverse (plan du lot 2, branche 10) : CHAQUE gabarit déclaré dans Notifier::MAILERS est rendu ici, dans
# les trois langues, avec des données piégées (photo du visiteur, signature au doigt d'un règlement, réponses au
# formulaire, téléphone, motif, données de Globex), puis contrôlé : jamais de photo, jamais de détail d'un règlement
# signé, rien d'une autre entité, pièces jointes limitées à une liste fermée. Un gabarit ajouté à Notifier sans
# constructeur ici fait échouer le méta-test : aucun nouvel e-mail n'échappe au contrôle. Les textes SMS (NOT-07) ont
# leur contrôle équivalent dans spec/services/notifier_sms_spec.rb (chaque gabarit de SmsText::TEMPLATES, trois langues).


RSpec.describe "E-mails : contenu minimal de tous les gabarits (NOT-04)", :roles do
  include_context "with every e-mail template"

  # Observation : la partie TEXTE d'un e-mail ne porte aucun astérisque de mise en forme
  # Markdown (un texte d'entité rédigé en Markdown y arrivait brut : « **Important** ») ; une date s'écrit « 2 décembre »,
  # jamais « 02 décembre » (ni « 02. Dezember »). Chaque gabarit de Notifier::MAILERS, dans les trois langues, rendu un
  # 1er décembre (dates à un chiffre), avec un texte d'entité en Markdown.
  # Jamais les minutes d'une heure (« 10:05 Uhr », « 10:05 h ») : seulement un jour (recontrôle de 24b0d3e8, rouge vu à
  # une minute réelle de 01 à 09).
  let(:zero_day) { /(?<![:\d])\b0[1-9]\.?\s+\p{L}/ }

  # Les données (visite, passage, signature : let! du contexte partagé) naissent SOUS l'horloge du 1er décembre 10h00,
  # jamais à l'heure réelle : la minute du lancement ne change plus rien au rendu.
  around(:each, :first_of_december) { |example| travel_to(Time.find_zone("Europe/Zurich").local(2026, 12, 1, 10, 0)) { example.run } }

  before do
    # ADM-13 : chaque gabarit personnalisable est rendu avec des textes d'entité (toutes les variables) ; les contrôles
    # NOT-04 ci-dessous portent donc aussi sur le rendu personnalisé.
    with_tenant(acme) do
      EmailTemplate::EDITABLE.product(%w[fr de en]).each do |template, locale|
        variables = EmailTemplate.variables_for(template) # G10 : chaque e-mail, avec les seules données de son contexte
        create(:email_template, template: template, locale: locale, subject: variables.first(2).map { |v| "{{#{v}}}" }.join(" — "),
                                intro: variables.map { |v| "{{#{v}}}" }.join(" "), outro: "Texte de l'entité.")
      end
    end
    with_tenant(globex) { create(:policy, title_i18n: { "fr" => "Charte Globex" }) }
    hall.site_tenant_for(globex).update_settings!(texts: { "waiting_area" => { "fr" => "Salon Globex" } })
  end


  it "contrôle chaque gabarit déclaré dans Notifier::MAILERS (méta-test)" do
    declared = Notifier::MAILERS.flat_map { |mailer, actions| actions.map { |action| "#{mailer}##{action}" } }
    expect(NOT04_TEMPLATE_BUILDERS.keys).to match_array(declared)
  end

  # (relecture du PDF du 28/11, 3.5 ; ordre d'Axionyx du 28/11, lot C) : l'objet de l'avis d'arrivée
  # disait « Votre visiteur est arrivé » (masculin seul), alors que la borne dit « prévenu·e ». Forme neutre en FR ; DE
  # (« Ihr Besuch ») et EN (« Your visitor ») sont déjà neutres. Objet par défaut (sans texte d'entité).
  it "HostMailer#visitor_arrived : objet par défaut à la forme neutre (FR/DE/EN)" do
    with_tenant(acme) { EmailTemplate.delete_all }
    expected = { "fr" => "Votre visite est arrivée\u00A0: Marie Curie (Radium SA)", "de" => "Ihr Besuch ist eingetroffen: Marie Curie (Radium SA)",
                 "en" => "Your visitor has arrived: Marie Curie (Radium SA)" }
    expected.each do |locale, subject|
      mail = with_tenant(acme) { I18n.with_locale(locale) { HostMailer.with(check_in: check_in).visitor_arrived.message } }
      expect(mail.subject).to eq(subject)
      expect(mail.subject).not_to match(/visiteur est arrivé /)
    end
  end

  # (ordre d'Axionyx du 28/11, lot C) : « Visiteur toujours présent après l'heure prévue » (masculin seul),
  # et « S'il est parti » dans le corps. Formes neutres en FR et DE ; EN (« Visitor still on site », « they ») déjà neutre.
  it "HostMailer#visitor_overstay : objet et consigne à la forme neutre (FR/DE/EN)" do
    with_tenant(acme) { EmailTemplate.delete_all } # objet par défaut (l'e-mail est éditable depuis G10)
    expected = { "fr" => [ "Visite toujours en cours après l'heure prévue (Hall commun)", "Si la personne est partie" ],
                 "de" => [ "Besuch nach der vorgesehenen Zeit noch vor Ort (Hall commun)", "Ist die Person gegangen" ],
                 "en" => [ "Visitor still on site after the expected time (Hall commun)", "If they have left" ] }
    expected.each do |locale, (subject, action)|
      mail = with_tenant(acme) { I18n.with_locale(locale) { HostMailer.with(check_in: check_in).visitor_overstay.message } }
      expect(mail.subject).to eq(subject)
      expect(mail.text_part.decoded).to include(action)
    end
  end

  # (ordre d'Axionyx du 28/11, lot C) : « Visite annulée par le visiteur » (masculin seul) ; DE et EN vérifiés.
  it "HostMailer#visitor_cancelled : objet à la forme neutre (FR/DE/EN)" do
    with_tenant(acme) { EmailTemplate.delete_all } # objet par défaut (l'e-mail est éditable depuis G10)
    expected = { "fr" => "Visite annulée par la personne invitée\u00A0: Marie Curie, ", "de" => "Besuch von der eingeladenen Person abgesagt: Marie Curie, ",
                 "en" => "Visit cancelled by the visitor: Marie Curie, " }
    expected.each do |locale, start|
      mail = with_tenant(acme) { I18n.with_locale(locale) { HostMailer.with(visit_visitor: participation).visitor_cancelled.message } }
      expect(mail.subject).to start_with(start)
    end
  end

  # Revue de TOUS les textes d'e-mail (objets et corps, toutes les branches : lus dans les fichiers de langue) : aucune
  # forme masculine seule. FR : « visiteur(s) », « administrateur(s) », « il est parti » ; DE : « Besucher », « Gastgeber »,
  # « Administrator » sans la forme féminine dans la même phrase ; EN : pronoms genrés (he, she, his, her, him).
  it "aucun texte d'e-mail à une forme non inclusive (FR/DE/EN, objets et corps)" do
    namespaces = %w[admin_mailer host_mailer parcel_mailer reception_mailer security_mailer visitor_mailer demo_sms]
    rules = {
      "fr" => ->(text) { text.match?(/\b(visiteurs?|administrateurs?)\b|\bil est parti\b/i) },
      "de" => lambda { |text|
        text.match?(/\bBesucher\b/) || (text.match?(/\bGastgeber\b/) && !text.include?("Gastgeberin")) ||
          (text.match?(/\bAdministrator\b/) && !text.include?("Administratorin"))
      },
      "en" => ->(text) { text.match?(/\b(he|she|his|her|him|hers)\b/i) }
    }
    offenders = rules.flat_map do |locale, rule|
      strings = YAML.load_file(Rails.root.join("config/locales/#{locale}.yml")).fetch(locale).slice(*namespaces)
      flatten = lambda do |node, path|
        node.is_a?(Hash) ? node.flat_map { |key, value| flatten.call(value, "#{path}.#{key}") } : [ [ path, node.to_s ] ]
      end
      flatten.call(strings, locale).select { |_path, text| rule.call(text) }
    end
    expect(offenders).to eq([])
  end


  it "le motif « jour à zéro » attrape un jour, jamais les minutes d'une heure" do
    expect([ "le 03 décembre", "03. Dezember", "Monday, 03 December" ].grep(zero_day).size).to eq(3)
    expect([ "à 10:05 h", "10:05 Uhr", "at 10:05.\nIf" ].grep(zero_day)).to eq([])
  end

  it "partie texte de TOUS les gabarits : ni astérisque Markdown ni jour à zéro initial (FR/DE/EN)", :first_of_december do
    with_tenant(acme) do
      EmailTemplate.update_all(intro: "**Important** : apportez une *pièce d'identité*.\n\n- badge visible\n* casque fourni", # rubocop:disable Rails/SkipsModelValidations
                               outro: "Merci, **{{visitor.first_name}}**.")
    end
    offenders = NOT04_TEMPLATE_BUILDERS.flat_map do |name, (params, _types)|
      mailer, action = name.split("#")
      %w[fr de en].filter_map do |locale|
        mail = with_tenant(acme) { I18n.with_locale(locale) { mailer.constantize.with(params.call(self)).public_send(action).message } }
        text = (mail.text_part || mail).decoded
        problems = []
        problems << "astérisque" if text.match?(/\*/)
        problems << "jour à zéro : #{text[zero_day]}" if text.match?(zero_day)
        "#{name} (#{locale}) : #{problems.join(', ')}" if problems.any?
      end
    end
    expect(offenders).to eq([])
  end

  # RGPD-03 (contrôle qualité du 28/11, file du coordinateur) : l'invitation cite la page PUBLIQUE de confidentialité de
  # SON entité (lien non personnel : UUID public de l'entité, aucun jeton), dans la langue de l'invitation.
  it "VisitorMailer#invitation : ligne « vos données » et lien public de confidentialité de l'entité (Acme ≠ Globex, FR/DE/EN)" do
    labels = { "fr" => "Comment vos données sont traitées", "de" => "Wie Ihre Daten verarbeitet werden", "en" => "How your data is processed" }
    globex_participation = with_tenant(globex) do
      visit = create(:visit, site: hall, host_user: create(:user, name: "Gina Globex"), scheduled_at: 1.day.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Lise", last_name: "Meitner", email: "lise@fission.example"))
    end
    { acme => participation, globex => globex_participation }.each do |tenant, invited|
      other = tenant == acme ? globex : acme
      labels.each do |locale, label|
        mail = with_tenant(tenant) { I18n.with_locale(locale) { VisitorMailer.with(visit_visitor: invited).invitation.message } }
        url = "/visit/privacy/#{tenant.public_id}?locale=#{locale}"
        html = mail.html_part.decoded
        expect([ mail.text_part.decoded.include?(label), mail.text_part.decoded.include?(url), html.include?(label), html.include?(url) ]).to all(be(true)), "#{tenant.slug} #{locale}"
        expect(mail.text_part.decoded + html).not_to include("/visit/privacy/#{other.public_id}")
        expect(mail.text_part.decoded).to include("#{url}&site=#{hall.public_id}") # point 18 : version publiée du site de la visite
      end
    end
  end

  # Retouche d'Axionyx (28/11 21h48) : dans les e-mails au visiteur, une date suivie d'une heure est liée par « à »
  # (FR), « um … Uhr » (DE), « at » (EN) : « le mercredi 2 décembre 2026 à 09h30 », jamais « … 2026 09h30 ».
  it "invitation, rappel, modification : « à » / « um … Uhr » / « at » entre la date et l'heure (FR/DE/EN)" do
    joined = { "fr" => /\d{4} à \d{2}h\d{2}/, "de" => /\d{4} um \d{2}:\d{2} Uhr/, "en" => /\d{4} at \d{2}:\d{2}/ }
    bare = /\d{4},? \d{2}[h:]\d{2}/
    offenders = %w[invitation reminder updated].product(joined.keys).filter_map do |action, locale|
      mail = with_tenant(acme) { I18n.with_locale(locale) { VisitorMailer.with(visit_visitor: participation).public_send(action).message } }
      text = mail.text_part.decoded
      "#{action} (#{locale})" unless text.match?(joined[locale]) && !text.match?(bare)
    end
    expect(offenders).to eq([])
  end

  # Relecture d'Axionyx de la capture DE (28/11 21h53) : typographie de la partie TEXTE de TOUS les gabarits.
  # - séparateur « : » selon la langue : FR précédé d'une espace insécable (U+00A0), DE et EN collé (jamais « Link : ») ;
  # - salutation (première ligne) suivie d'une virgule dans les trois langues ;
  # - DE : « verarbeitet » (traitement des données, décision RGPD-03), jamais « bearbeitet ».
  it "partie texte de TOUS les gabarits : « : » selon la langue, salutation avec virgule, « verarbeitet » (FR/DE/EN)" do
    offenders = NOT04_TEMPLATE_BUILDERS.flat_map do |name, (params, _types)|
      mailer, action = name.split("#")
      %w[fr de en].filter_map do |locale|
        mail = with_tenant(acme) { I18n.with_locale(locale) { mailer.constantize.with(params.call(self)).public_send(action).message } }
        text = (mail.text_part || mail).decoded
        # Hors typographie : adresses, heures, noms de tâche (« seuil:rescue_account ») et texte EXACT d'un SMS cité par
        # l'e-mail de démonstration (alphabet GSM : jamais d'espace insécable dans un SMS).
        sms_label = I18n.with_locale(locale) { I18n.t("demo_sms.body") }
        prose = text.split(sms_label).first.gsub(%r{https?://\S+}, "")
        separators = prose.scan(/(.):(?=\s|\z)/).flatten
        problems = []
        problems << "« : » sans espace insécable" if locale == "fr" && separators.any? { |before| before != "\u00A0" }
        # L'e-mail d'un SMS de démonstration suit la langue de la notification (ici FR), pas celle du rendu.
        french_sms = name == "DemoSmsMailer#sms"
        problems << "espace avant « : »" if locale != "fr" && !french_sms && separators.any? { |before| before.match?(/[\s\u00A0]/) }
        greeting = text.lines.map(&:strip).find(&:present?).to_s
        problems << "salutation sans virgule (#{greeting})" if greeting.match?(/\A(Bonjour|Guten Tag|Hello)\b/) && !greeting.end_with?(",")
        problems << "bearbeitet" if text.include?("bearbeitet")
        "#{name} (#{locale}) : #{problems.join(', ')}" if problems.any?
      end
    end
    expect(offenders).to eq([])
  end

  # V2 point 6b : le motif n'est jamais dans l'invitation, la modification, le rappel ni le
  # rendez-vous, SAUF si l'entité active « Inclure le motif dans l'invitation » ; il y est alors partout (texte, HTML,
  # DESCRIPTION de l'agenda), dans les trois langues, et jamais dans les autres e-mails.
  it "motif : absent par défaut, présent partout (e-mail et rendez-vous) quand l'entité l'active (FR/DE/EN)" do
    render = lambda do |action, locale|
      mail = with_tenant(acme) { I18n.with_locale(locale) { VisitorMailer.with(visit_visitor: participation, calendar: []).public_send(action).message } }
      mail.all_parts.select { |p| p.mime_type.to_s.start_with?("text/") }.map { |p| p.decoded.gsub(/\r\n[ \t]/, "") }
    end
    %w[fr de en].product(%w[invitation updated reminder]).each do |locale, action|
      expect(render.call(action, locale).join).not_to include("Négociation confidentielle"), "#{action} (#{locale})"
    end
    acme.update!(include_purpose: true)
    %w[fr de en].product(%w[invitation updated reminder]).each do |locale, action|
      expect(render.call(action, locale)).to all(include("Négociation confidentielle")), "#{action} (#{locale})"
    end
    host_mail = with_tenant(acme) { HostMailer.with(check_in: check_in).visitor_arrived.message }
    expect(host_mail.all_parts.map(&:decoded).join).not_to include("Négociation")
  end

  NOT04_TEMPLATE_BUILDERS.each do |name, (params, allowed_types)|
    mailer, action = name.split("#")

    it "#{name} : ni photo, ni règlement signé, ni réponses, ni Globex, pièces jointes de la liste fermée (FR/DE/EN)" do
      %w[fr de en].each do |locale|
        mail = with_tenant(acme) { I18n.with_locale(locale) { mailer.constantize.with(params.call(self)).public_send(action).message } }
        # Toutes les parties texte, à toute profondeur : depuis V2-6, le texte et le HTML sont dans multipart/alternative (et
        # related), avec le rendez-vous text/calendar, contrôlé lui aussi.
        parts = mail.multipart? ? mail.all_parts.select { |p| p.mime_type.to_s.start_with?("text/") } : [ mail ]
        body = ([ mail.subject ] + parts.map(&:decoded)).join("\n")
        expect(body).not_to include("portrait-curie", "Globex", "Charte Globex", "Salon Globex", "VD 123", "Négociation")
        expect(body).not_to include(signature.image_sha256, signature.policy_sha256.to_s)
        expect(body).not_to match(/signiert|signé le|signed on|Unterschrift|signature/i)
        attachments = mail.attachments.map { |a| [ a.filename, a.mime_type ] }
        expect(attachments.map(&:last) - allowed_types).to eq([]), "#{name} (#{locale}) : pièce jointe hors liste #{attachments.inspect}"
        expect(attachments.map(&:first).grep(/portrait|signature|photo/i)).to eq([])
        expect(body).not_to include("+41 21 555", "marie@radium.example") if mailer != "VisitorMailer"
      end
    end
  end
end
