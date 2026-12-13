# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-03, KIO-07, KIO-09 (contredites), V2-3 et V2-4 (Axionyx 02/12, vocal 42 : « en j'ai un rendez-vous,
# il y a l'option de mettre le QR code, sinon c'est l'adresse e-mail … il n'y a pas d'autocomplétion … bonjour Madame
# Exempla … quand on quitte le bâtiment »). Décisions A7, Q5, Q6 d'Axionyx. iPad paysage 1024×768 et portrait 820×1180,
# gestes au doigt (toucher), frappe au clavier virtuel à cadence humaine.
# - « J'ai un rendez-vous » : caméra QR ou champ e-mail (type email, sans autocomplétion, capitalisation ni correcteur) ;
#   AUCUNE requête pendant la frappe (requêtes relevées par Playwright), une seule à la validation ; aucune liste de noms.
# - Avant « C'est bien moi » : « Camille E. ? » seulement (décision d'Axionyx de 22h00) ; puis la salutation en tête du
#   parcours et au récapitulatif ; une adresse partagée donne « Qui êtes-vous ? ».
# - Départ par e-mail : « Jean S. ? » et « Confirmer mon départ », puis « Au revoir Monsieur Specimen » à l'au revoir.
# - Visiteur attendu sans e-mail (Q6) : QR ou accueil, dit à l'écran.
RSpec.describe "V2-3/V2-4 : rendez-vous et départ par e-mail, salutation", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:captures) { Rails.root.join("tmp/recette/captures") }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def tap_button(text)
    expect(page).to have_button(text, disabled: false)
    with_page { |pw| pw.get_by_role("button", name: text).first.tap_point }
  end

  def invite(first, last, email, salutation)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: first, last_name: last, email: email, salutation: salutation)
      create(:visit_visitor, visit: create(:visit, site: site, scheduled_at: 1.hour.from_now), visitor: visitor)
    end
  end

  # Requêtes de la page vers /kiosk (hors battement de la tablette), relevées pendant le bloc.
  def kiosk_requests_during
    seen = []
    # Jamais d'exception dans l'écouteur (data:, blob:… n'ont pas de chemin) : il tourne dans le fil de Playwright.
    listener = lambda do |request|
      path = URI(request.url).path.to_s rescue "" # rubocop:disable Style/RescueModifier
      seen << "#{request.method} #{path}" if path.start_with?("/kiosk/")
    end
    with_page { |pw| pw.on("request", listener) }
    begin
      yield
    ensure
      with_page { |pw| pw.off("request", listener) }
    end
    seen.reject { |r| r.end_with?("/kiosk/heartbeat") }
  end

  def type_email(email)
    with_page do |pw|
      pw.locator("#appointment-email").tap_point
      pw.keyboard.type(email, delay: 90) # cadence humaine
    end
  end

  { ipad_landscape: "1024", ipad_portrait: "820" }.each do |driver, width|
    it "arrivée par e-mail : rien ne part pendant la frappe, salutation avant confirmation, puis récapitulatif (#{width} px)", :aggregate_failures do
      driven_by driver
      invite("Camille", "Exempla", "camille.exempla@exemple.ch", "ms")
      activate_kiosk(create(:kiosk, site: site))
      tap_button("J'ai un rendez-vous")
      expect(page).to have_css("[data-testid='qr-scanner']")
      field = find("#appointment-email")
      expect(field[:type]).to eq("email")
      expect([ field[:autocomplete], field[:spellcheck], field[:autocorrect] ]).to eq(%w[off false off])
      expect(field[:autocapitalize]).to be_in(%w[off none]) # « off » se lit « none » dans la propriété du DOM
      expect(page).to have_text("Pas d'adresse e-mail ? Présentez le QR de votre invitation ou adressez-vous à l'accueil.")
      typed = kiosk_requests_during { type_email("Camille.Exempla@exemple.ch") }
      expect(typed).to eq([]) # aucune requête pendant la frappe
      expect(page).to have_no_css("[data-testid='expected-results'], #expected-query")
      sent = kiosk_requests_during do
        tap_button("Valider")
        expect(page).to have_css("[data-testid='identity-confirm']", text: "Camille E. ?")
      end
      expect(sent).to eq([ "POST /kiosk/arrivals/by_email" ])
      expect(page).to have_button("Ce n'est pas moi")
      expect(page).to have_no_text("Exempla") # décision 22h00 : ni nom complet, ni hôte, ni salutation avant « C'est bien moi »
      page.save_screenshot(captures.join("v2-point3-salutation-#{width}.png").to_s)
      tap_button("C'est bien moi")
      expect(page).to have_css("[data-testid='summary']")
      expect(page).to have_css("[data-testid='greeting']", text: "Bonjour Madame Exempla")
      expect(with_tenant(acme) { CheckIn.sole.visitor.last_name }).to eq("Exempla")
    end
  end

  it "« Ce n'est pas moi » revient à l'accueil sans arrivée" do
    driven_by :ipad_landscape
    invite("Camille", "Exempla", "camille.exempla@exemple.ch", "ms")
    activate_kiosk(create(:kiosk, site: site))
    tap_button("J'ai un rendez-vous")
    type_email("camille.exempla@exemple.ch")
    tap_button("Valider")
    expect(page).to have_text("Camille E. ?")
    tap_button("Ce n'est pas moi")
    expect(page).to have_css("[data-testid='action-choice']")
    expect(with_tenant(acme) { CheckIn.count }).to eq(0)
  end

  it "adresse partagée : « Qui êtes-vous ? », prénom et initiale seulement, chacun arrive (décision 22h00, (3))" do
    driven_by :ipad_landscape
    invite("Marie", "Curie", "famille@radium.example", "ms")
    invite("Pierre", "Curie", "famille@radium.example", "mr")
    activate_kiosk(create(:kiosk, site: site))
    tap_button("J'ai un rendez-vous")
    type_email("famille@radium.example")
    tap_button("Valider")
    expect(page).to have_css("h1", text: "Qui êtes-vous ?")
    expect(page).to have_button("Marie C.").and have_button("Pierre C.")
    expect(page).to have_no_text("Curie")
    tap_button("Pierre C.")
    expect(page).to have_css("[data-testid='greeting']", text: "Bonjour Monsieur Curie")
    tap_button("Terminer")
    tap_button("J'ai un rendez-vous") # Pierre est arrivé : il ne reste que Marie
    type_email("famille@radium.example")
    tap_button("Valider")
    expect(page).to have_css("[data-testid='identity-confirm']", text: "Marie C. ?")
    tap_button("C'est bien moi")
    expect(page).to have_css("[data-testid='greeting']", text: "Bonjour Madame Curie")
    expect(page).to have_css("[data-testid='summary']")
    expect(with_tenant(acme) { CheckIn.all.map { |c| c.visitor.first_name }.sort }).to eq(%w[Marie Pierre])
  end

  it "adresse inconnue : message neutre, aucune liste" do
    driven_by :ipad_portrait
    activate_kiosk(create(:kiosk, site: site))
    tap_button("J'ai un rendez-vous")
    type_email("personne@exemple.ch")
    tap_button("Valider")
    expect(page).to have_css("[role='alert']", text: "Aucun rendez-vous aujourd'hui pour cette adresse.")
    expect(page).to have_no_text("Ex…")
  end

  { ipad_landscape: "1024", ipad_portrait: "820" }.each do |driver, width|
    it "départ par e-mail : « Au revoir Monsieur Specimen » avant la confirmation et à l'au revoir (#{width} px)" do
      driven_by driver
      vv = invite("Jean", "Specimen", "jean.specimen@exemple.ch", "mr")
      check_in = with_tenant(acme) { ArrivalRecorder.announced!(vv, site: site, origin: "desk") }
      activate_kiosk(create(:kiosk, site: site))
      tap_button("Je quitte le bâtiment")
      expect(page).to have_css("[data-testid='qr-scanner']")
      expect(page).to have_no_css("#present-query")
      typed = kiosk_requests_during do
        with_page do |pw|
          pw.locator("#departure-email").tap_point
          pw.keyboard.type("jean.specimen@exemple.ch", delay: 90)
        end
      end
      expect(typed).to eq([])
      tap_button("Valider")
      expect(page).to have_css("[data-testid='departure-confirm']", text: "Jean S. ?")
      expect(page).to have_button("Ce n'est pas moi")
      tap_button("Confirmer mon départ")
      expect(page).to have_css("[data-testid='goodbye']", text: "Au revoir Monsieur Specimen")
      page.save_screenshot(captures.join("v2-point3-depart-#{width}.png").to_s)
      expect(with_tenant(acme) { check_in.reload.left_at }).to be_present
    end
  end
end
