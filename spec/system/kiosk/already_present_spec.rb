# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-01, REC-05, KIO-03, KIO-04, REC-04 (constat d'Axionyx cadré par Axionyx le 28/11 20h35,
# règle 5). De l'écran à l'effet, sur iPad émulé (paysage, gestes au doigt, cadence humaine) :
# - sans rendez-vous deux fois, même nom et même e-mail : au second passage, la ligne rouge « Un passage est déjà
#   ouvert à votre nom. Adressez-vous à l'accueil. » s'affiche, le récapitulatif ne s'ouvre pas, aucun badge, e-mail ni
#   job ;
# - pré-annoncé déjà présent (QR) : même message, rien d'enregistré ;
# - poste d'accueil : avertissement et « Ouvrir le passage en cours », qui mène à « Sur site » où la personne figure.
# Chaque écran passe axe-core (expect_accessible).
RSpec.describe "Passage déjà ouvert : borne et accueil (URG-01, REC-05)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:delivery) { with_tenant(acme) { VisitorType.install_defaults!.find { |type| type.key == "delivery" } } }
  let(:favre) { User.find_or_create_by!(login: "d.favre") { |u| u.name = "David Favre" } }

  before do
    map_groups!(acme)
    delivery
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def tap_button(text)
    expect(page).to have_button(text, disabled: false)
    with_page { |pw| pw.get_by_role("button", name: text).first.tap_point }
    sleep 0.25 # cadence d'un doigt entre deux touchers
  end

  def open_kiosk
    activate_kiosk(create(:kiosk, site: hall))
    expect(page).to have_css("[data-testid='entity-choice']")
    tap_button("Français")
    tap_button("Acme SA")
    expect(page).to have_css("[data-testid='action-choice']")
  end

  def walk_in!
    tap_button("Je n'ai pas de rendez-vous")
    tap_button("Livreur")
    fill_in "Prénom", with: "Lise"
    fill_in "Nom", with: "Meitner"
    fill_in "E-mail", with: "lise.meitner@visiteurs.example"
    tap_button("Continuer")
    fill_in(find("#host-query")[:id], with: "Fav")
    tap_button("David Favre")
  end

  # Écran d'identité rempli puis « Continuer » (sans rendez-vous).
  def identity_only!(type, first, last, email)
    tap_button("Je n'ai pas de rendez-vous")
    tap_button(type)
    fill_in "Prénom", with: first
    fill_in "Nom", with: last
    fill_in "E-mail", with: email
    tap_button("Continuer")
  end

  # Parcours sans rendez-vous jusqu'à l'écran de l'hôte, sans valider.
  def up_to_host!(first, last, email)
    expect(page).to have_css("[data-testid='entity-choice']")
    tap_button("Français")
    tap_button("Acme SA")
    tap_button("Je n'ai pas de rendez-vous")
    tap_button("Livreur")
    fill_in "Prénom", with: first
    fill_in "Nom", with: last
    fill_in "E-mail", with: email
    tap_button("Continuer")
    fill_in(find("#host-query")[:id], with: "Fav")
    expect(page).to have_button("David Favre")
  end

  def effects = with_tenant(acme) { [ CheckIn.count, Badge.count, Notification.count ] } + [ SolidQueue::Job.count ]

  def expect_refused!
    expect(page).to have_css("[data-testid='kiosk-base-error']", text: "Un passage est déjà ouvert à votre nom. Adressez-vous à l'accueil.")
    expect(page).to have_no_css("[data-testid='summary']")
    expect(page).to have_no_content(/\d{1,2}:\d{2}/) # ni heure ni détail du passage en cours
    expect_accessible("borne, passage déjà ouvert")
  end

  describe "à la borne (iPad en paysage)" do
    before { driven_by :ipad_landscape_camera }

    it "refuse le second « sans rendez-vous » de la même personne : ligne rouge, pas de récapitulatif, aucun effet" do
      open_kiosk
      walk_in!
      expect(page).to have_css("[data-testid='summary']")
      tap_button("Terminer")
      tap_button("Français")
      tap_button("Acme SA")
      before = effects
      identity_only!("Livreur", "Lise", "Meitner", "lise.meitner@visiteurs.example")
      expect_refused!
      expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='identity']") # refus dès l'identité (29/11 01h24)
      expect(effects).to eq(before) # ni passage, ni badge, ni e-mail, ni job
      expect(with_tenant(acme) { CheckIn.present.count }).to eq(1)
    end

    # Contrôle d'Axionyx du 29/11 01h24 (règle 5) : une personne déjà présente n'arrive jamais à l'écran du règlement ;
    # aucune signature n'est demandée ni enregistrée.
    it "refuse dès l'identité une personne déjà présente : ni hôte, ni règlement, ni signature" do
      with_tenant(acme) do
        create(:policy, kind: "internal", version: 1, active: true, validity_days: 365)
        visitor = create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example")
        ArrivalRecorder.walk_in!(site: hall, visitor: visitor, host_user: favre, visitor_type: delivery, origin: "desk")
      end
      open_kiosk
      identity_only!("Visiteur", "Marie", "Curie", "marie@radium.example")
      expect_refused!
      expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='identity']")
      expect(page).to have_no_css("#host-query").and have_no_css("[data-testid='signature-pad']")
      expect(with_tenant(acme) { [ Signature.count, CheckIn.count ] }).to eq([ 0, 1 ])
    end

    it "refuse l'arrivée pré-annoncée (QR) d'une personne déjà présente, avec le même message" do
      participation = with_tenant(acme) do
        visitor = create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example")
        ArrivalRecorder.walk_in!(site: hall, visitor: visitor, host_user: favre, visitor_type: delivery, origin: "desk")
        create(:visit_visitor, visit: create(:visit, site: hall, visitor_type: delivery, host_user: favre, scheduled_at: Time.current), visitor: visitor)
      end
      open_kiosk
      tap_button("J'ai un rendez-vous")
      expect(page).to have_css("[data-testid='qr-scanner']")
      before = effects
      present_qr(with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") })
      tap_button("C'est bien moi") # V2-4 : salutation avant de continuer
      tap_button("Continuer") if page.has_button?("Continuer", wait: 2)
      expect_refused!
      expect(effects).to eq(before)
    end
  end

  it "avertit l'accueil et mène au passage en cours sur « Sur site »" do
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner", email: "lise.meitner@visiteurs.example")
      ArrivalRecorder.walk_in!(site: hall, visitor: visitor, host_user: favre, visitor_type: delivery, origin: "kiosk")
    end
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Registre" }
    click_button "Visiteur sans rendez-vous"
    within("[data-testid='desk-walk-in']") do
      select "Livreur", from: "Type de visite"
      find("[data-field='first_name'] input").fill_in(with: "Lise")
      find("[data-field='last_name'] input").fill_in(with: "Meitner")
      find("[data-field='email'] input").fill_in(with: "lise.meitner@visiteurs.example")
      fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
      click_button "David Favre"
      click_button "Enregistrer l'arrivée"
    end
    alert = find("[data-testid='already-present']")
    expect(alert).to have_content("Un passage est déjà ouvert pour cette personne sur ce site")
    expect_accessible("accueil, passage déjà ouvert")
    expect(with_tenant(acme) { CheckIn.present.count }).to eq(1)
    within(alert) { click_link "Ouvrir le passage en cours" }
    within("[data-testid='presence']") { expect(page).to have_content("Lise Meitner") } # attend la navigation
    expect(page.evaluate_script("location.hash")).to eq("#/presence")
  end

  # Contrôle d'Axionyx du 28/11 21h11 : deux onglets de la MÊME borne, même personne NOUVELLE, validés au même moment.
  it "n'enregistre qu'une arrivée quand deux onglets de la même borne valident la même personne en même temps" do
    driven_by :ipad_landscape
    activate_kiosk(create(:kiosk, site: hall))
    tabs = [ page.current_window, open_new_window ]
    within_window(tabs.last) { visit "/kiosk" }
    tabs.each { |tab| within_window(tab) { up_to_host!("Tina", "Onglets", "tina.onglets@visiteurs.example") } }
    # Les deux validations partent ensemble (sans attendre la réponse de la première).
    tabs.each { |tab| within_window(tab) { page.execute_script("[...document.querySelectorAll('button')].find((b) => b.textContent.includes('David Favre')).click()") } }
    outcomes = tabs.map do |tab|
      within_window(tab) do
        expect(page).to have_css("[data-testid='summary'], [data-testid='kiosk-base-error']")
        page.has_css?("[data-testid='summary']", wait: 0) ? :summary : :refused
      end
    end
    expect(outcomes.tally).to eq(summary: 1, refused: 1), with_tenant(acme) { [ Visitor.pluck(:id, :name_normalized), CheckIn.pluck(:id, :visitor_id, :left_at) ].inspect }
    expect(with_tenant(acme) { [ Visitor.where(last_name_normalized: "onglets").count, CheckIn.present.count ] }).to eq([ 1, 1 ])
  end
end
