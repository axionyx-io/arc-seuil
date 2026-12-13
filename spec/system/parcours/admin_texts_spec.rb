# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-13 (e-mails sortants paramétrés par entité et par langue : objet, texte, pièces jointes),
# RGPD-03 (texte de confidentialité de l'entité affiché au visiteur au kiosque). Parcours de bout en bout : réglage dans
# « E-mails » et « Entité », puis effet réel : l'invitation envoyée (job de la file exécuté) dans chaque langue, et le
# texte lu par le visiteur sur la tablette.
RSpec.describe "Parcours : textes des e-mails et de confidentialité, jusqu'à l'envoi et au kiosque (ADM-13, RGPD-03)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) do
    create(:site, name: "Acme — siège", tenants: [ acme ]).tap do |record|
      record.access_plan.attach(io: File.open(Rails.root.join("spec/fixtures/files/theme/fond.png")), filename: "plan.png", content_type: "image/png")
    end
  end

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  # Écran E-mails dans l'éditeur riche (V2 point 15, G10) : l'invitation choisie dans la liste, la langue, l'objet tapé
  # dans son champ, l'introduction tapée en tête du corps avec un passage en gras (Ctrl+B), les plans, puis Enregistrer.
  def customize(locale, subject:, intro:, bold:, plans:)
    find("nav.email-list").click_button("Invitation au visiteur")
    select locale, from: "Langue"
    subject_box = find(".subject-field-box .ProseMirror")
    subject_box.click
    subject_box.send_keys(subject)
    body = find(".rt-editor .ProseMirror")
    body.find("p", match: :first).click
    body.send_keys(:end, :enter, intro, [ :control, "b" ], bold, [ :control, "b" ], ".") # nouveau paragraphe d'introduction
    plans ? check("Joindre les plans d'accès et de parking du site") : uncheck("Joindre les plans d'accès et de parking du site")
    accept_confirm { click_button "Enregistrer" }
    expect(page).to have_content("Enregistré : utilisé pour les prochains envois.")
    # Le message « enregistré » du réglage précédent reste affiché : on attend l'enregistrement de CE réglage en base
    # (test fragile trouvé le 13/11 : le second envoi partait avant l'écriture du texte allemand).
    page.document.synchronize do
      raise Capybara::ExpectationNotMet unless with_tenant(acme) { EmailTemplate.exists?(template: "visitor_mailer.invitation", locale: locale.downcase, subject: subject) }
    end
  end

  # Visite créée à l'écran par la réception, puis l'envoi que la file exécuterait : rend l'e-mail livré.
  def invite(name)
    within("nav.sidebar") { click_link "Visites" }
    click_link "Nouvelle visite"
    fill_in "Choisir l'hôte (3 lettres au moins)", with: "Kel"
    click_button "Beat Keller"
    within("[data-testid='visitors']") do
      find("input[aria-label='Nom']").fill_in(with: name)
      find("input[aria-label='E-mail']").fill_in(with: "#{name.downcase}@radium.example")
    end
    click_button "Enregistrer la visite"
    expect(page).to have_css("[data-testid='visits']", text: "Beat Keller")
    job = SolidQueue::Job.where(class_name: "NotificationDeliveryJob").order(:id).last
    ActiveJob::Base.execute(job.arguments)
    ActionMailer::Base.deliveries.last
  end

  it "envoie l'invitation avec l'objet, l'introduction et les pièces jointes réglés pour la langue de l'entité" do
    ActionMailer::Base.deliveries.clear
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "E-mails" }
    customize("FR", subject: "Votre venue chez Acme", intro: "Bienvenue ", bold: "chez nous", plans: false)
    customize("DE", subject: "Ihr Besuch bei Acme", intro: "Herzlich ", bold: "willkommen", plans: true)

    french = invite("Curie")
    expect(french.subject).to eq("Votre venue chez Acme")
    expect(french.html_part.body.decoded).to match(%r{<p[^>]*>Bienvenue ?<strong> ?chez nous</strong>\.</p>}) # l'espace peut entrer dans le gras (frappe)
    expect(french.attachments.map(&:filename)).not_to include(a_string_starting_with("plan"))

    within("nav.sidebar") { click_link "Entité" }
    select "Deutsch", from: "Langue par défaut" # nom de la langue lu dans son fichier (KIO-02)
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    german = invite("Meitner")
    expect(german.subject).to eq("Ihr Besuch bei Acme")
    expect(german.html_part.body.decoded).to match(%r{<p[^>]*>Herzlich ?<strong> ?willkommen</strong>\.</p>})
    expect(german.attachments.map(&:filename)).to include(a_string_matching(/\.png\z/).and(satisfy { |name| name != "qr.png" }))
  end

  # V2 point 15 (reste, 08/12) : la confidentialité se saisit dans l'éditeur riche (un passage en gras, Ctrl+B) et la
  # tablette montre la MÊME mise en forme (HTML de notre rendu serveur), après « Publier ».
  it "affiche au kiosque le texte de confidentialité saisi par l'administrateur, mise en forme comprise" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Entité" }
    editor = find("[data-testid=rich-privacy_text] .ProseMirror")
    editor.click
    editor.send_keys([ :control, "a" ], :backspace, "Acme conserve votre passage ", [ :control, "b" ], "12 mois", [ :control, "b" ],
                     ". Contact : dpo@acme.example")
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    # Point 18 de la V2 (lot 3, gel paresseux du 07/12) : ce qui est enregistré à l'écran n'atteint la tablette qu'à « Publier ».
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }

    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    click_button "Confidentialité : comment vos données sont traitées"
    expect(page).to have_css("#kiosk-privacy-text", text: "Acme conserve votre passage 12 mois. Contact : dpo@acme.example")
    expect(page).to have_css("#kiosk-privacy-text.kiosk-rich strong", text: "12 mois")
    expect(find("#kiosk-privacy-text").text).not_to include("<", "**") # du HTML rendu, jamais du balisage affiché
  end
end
