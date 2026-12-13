# frozen_string_literal: true

# Exigences couvertes : V2 point 15 (éditeur type Word pour les e-mails, A1), G10 (les 22 e-mails éditables à l'écran),
# ADM-13. Geste complet : choisir un e-mail dans la liste, écrire en gras dans le corps, enregistrer (confirmé), puis
# l'e-mail réellement remis porte le texte, ses blocs obligatoires (QR, liens) et le nom du visiteur.
require "rails_helper"

RSpec.describe "E-mails : corps rédigé dans l'éditeur puis envoyé (V2 point 15, G10)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "les 22 e-mails sont listés par leur nom ; le corps écrit en gras part dans l'invitation suivante" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- geste entier, de la liste à l'e-mail remis
    sign_in_through_ui("b.keller")
    visit "/app#/admin/email_templates"
    list = find("nav.email-list")
    expect(list).to have_css("button.email-list-item", count: 22)
    expect(list).to have_button("Alerte de la liste de surveillance")
    expect(list.text).not_to match(/_mailer|\bmailer\b/) # aucune clé technique à l'écran

    # Données propres à chaque e-mail, offertes par le menu « Données » (pastilles) ; aucune syntaxe {{…}} à l'écran (E-M3).
    data_menu = lambda do
      within(".rt-editor .rt-ribbon") { click_button "Données" }
      find(".rt-editor .rt-popover").text.tap { within(".rt-editor .rt-ribbon") { click_button "Données" } }
    end
    list.click_button("Colis reçu")
    expect(data_menu.call).to include("Nom du destinataire")
    expect(page).to have_no_text("{{")
    list.click_button("Invitation au visiteur")
    expect(data_menu.call).not_to include("Nom du destinataire")
    # Objet par défaut réel montré (E-M2), rendu par le mailer sur l'exemple.
    expect(find("[data-testid=email-default-subject]")).to have_text(/Objet par défaut.*\S+/)

    editor = find(".rt-editor .ProseMirror")
    editor.find("p", match: :first).click # la salutation
    editor.send_keys(:end, :enter, [ :control, "b" ], "Parking P2 réservé", [ :control, "b" ])
    # Un bloc obligatoire sélectionné puis tapé dessus ne disparaît pas (verrou de l'éditeur).
    editor.find(".rt-smart-block[data-smart-block='arrival_qr']").click
    editor.send_keys("x", :backspace)
    expect(editor).to have_css(".rt-smart-block", count: 3)
    accept_confirm("Enregistrer cet e-mail ? Il sera utilisé pour les prochains envois.") { click_button "Enregistrer" }
    expect(page).to have_css("[data-testid='email-templates'] [role='status']", text: "Enregistré : utilisé pour les prochains envois.")
    expect(find("button[data-template='visitor_mailer.invitation']")).to have_text("personnalisé")

    mail = with_tenant(acme) do
      visit_record = create(:visit, site: hall, scheduled_at: 2.days.from_now, host_user: create(:user, name: "David Favre"))
      participation = create(:visit_visitor, visit: visit_record, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "m@ex.ch"))
      I18n.with_locale(:fr) { VisitorMailer.with(visit_visitor: participation).invitation.message }
    end
    expect(mail.html_part.decoded).to include("<strong>Parking P2 réservé</strong>", "Marie Curie")
    expect(mail.text_part.decoded).to include("Parking P2 réservé")
    expect(mail.attachments.map(&:filename)).to include("qr.png")
  end

  # Contrôle G10 du 02/12 18h15 : changer d'e-mail ou de langue n'efface jamais un corps non enregistré ; l'objet prend
  # les données en pastilles (menu « Données »), jamais en accolades tapées.
  it "garde le brouillon par e-mail et par langue, demande avant de quitter, et l'objet porte une pastille de donnée" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- geste entier, du brouillon à l'e-mail remis
    sign_in_through_ui("b.keller")
    visit "/app#/admin/email_templates"
    list = find("nav.email-list")
    list.click_button("Invitation au visiteur")
    body = find(".rt-editor .ProseMirror")
    body.find("p", match: :first).click
    body.send_keys(:end, :enter, "Brouillon FR de l'invitation")

    list.click_button("Rappel de la veille")
    expect(page).to have_no_css(".rt-editor .ProseMirror", text: "Brouillon FR de l'invitation")
    expect(find("button[data-template='visitor_mailer.invitation']")).to have_css("[data-testid=email-draft]", text: "non enregistré")
    list.click_button("Invitation au visiteur")
    expect(page).to have_css(".rt-editor .ProseMirror", text: "Brouillon FR de l'invitation")

    select "DE", from: "Langue"
    expect(page).to have_no_css(".rt-editor .ProseMirror", text: "Brouillon FR de l'invitation")
    select "FR — non enregistré", from: "Langue"
    expect(page).to have_css(".rt-editor .ProseMirror", text: "Brouillon FR de l'invitation")

    subject = find("#email-subject")
    subject.click
    subject.send_keys("Bienvenue ")
    find(".subject-field").click_button("Données")
    find(".subject-field [role=menu]").click_button("Prénom du visiteur")
    expect(subject).to have_css(".rt-var-chip", text: "Prénom du visiteur")
    expect(subject.text).not_to include("{{")

    dismiss_confirm(/Quitter cet écran/) { find("a[href='#/']", match: :first).click }
    expect(page).to have_css("[data-testid='email-templates']")

    accept_confirm("Enregistrer cet e-mail ? Il sera utilisé pour les prochains envois.") { click_button "Enregistrer" }
    expect(page).to have_css("[data-testid='email-templates'] [role='status']", text: "Enregistré")
    expect(find("button[data-template='visitor_mailer.invitation']")).to have_no_css("[data-testid=email-draft]")
    expect(with_tenant(acme) { EmailTemplate.find_by!(template: "visitor_mailer.invitation", locale: "fr").subject }).to eq("Bienvenue {{visitor.first_name}}")
  end
end
