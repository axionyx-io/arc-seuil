# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-03 (devoir d'information nLPD/RGPD ; contrôle qualité du 28/11, Axionyx 20h28), KIO-03,
# KIO-06, CDC §7.5. Le visiteur PRÉ-ANNONCÉ ne passe ni par l'identité ni par le formulaire, où le sans-rendez-vous lit
# le texte de confidentialité : sur le récapitulatif, une mention courte et un bouton « Confidentialité » ouvrent le
# texte de l'entité DE LA VISITE en panneau, sans écran de plus (4 écrans au plus, data-screen inchangé), par QR comme
# par e-mail (V2-3 : plus de recherche du nom ; salutation et « C'est bien moi » avant de continuer, V2-4), en émulation iPad (paysage et portrait, gestes au doigt à cadence humaine), dans la langue
# choisie ; au clavier : focus dans le panneau, Tab qui y reste, Échap qui le ferme et rend le focus au bouton. Sur un
# accueil partagé, Acme et Globex ont chacune SON texte, jamais celui de l'autre. Le sans-rendez-vous est inchangé.
RSpec.describe "Kiosque : confidentialité du visiteur pré-annoncé (RGPD-03)", :midday, :roles, type: :system do
  # Texte long (près des 2 000 caractères permis) : il défile dans sa zone.
  let(:acme_fr) { "Acme SA traite vos données de visite pour la sécurité du site. Contact : dpo@acme.example. " * 21 }
  let(:acme_de) { "Acme SA verarbeitet Ihre Besuchsdaten für die Sicherheit des Standorts." }
  let(:globex_fr) { "Globex SA conserve vos données 30 jours, puis les efface." }
  let(:globex_de) { "Globex SA bewahrt Ihre Daten 30 Tage auf und löscht sie danach." }
  let(:acme) { create(:tenant, :acme, locales: %w[fr de en], privacy_text: { "fr" => acme_fr, "de" => acme_de }) }
  let(:globex) { create(:tenant, :globex, locales: %w[fr de en], privacy_text: { "fr" => globex_fr, "de" => globex_de }) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:collector) do
    <<~JS
      window.__csp = [];
      document.addEventListener('securitypolicyviolation', (e) => window.__csp.push(`${e.violatedDirective} ${e.blockedURI || 'inline'}`));
    JS
  end
  let!(:acme_invited) { invite(acme, "Marie", "Curie") }

  before { invite(globex, "Paul", "Dirac") }

  def invite(tenant, first, last)
    with_tenant(tenant) do
      VisitorType.install_defaults!
      visit = create(:visit, site: hall, scheduled_at: Time.current, host_user: create(:user, name: "Hôte #{tenant.name}"),
                             visitor_type: VisitorType.find_by!(key: "visitor"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: first, last_name: last, email: "#{last.downcase}@exemple.ch"))
    end
  end


  # Pilote iPad choisi, puis collecteur des violations de la CSP posé dans CE navigateur.
  def drive(driver)
    driven_by driver
    page.driver.with_playwright_page { |pw| pw.context.add_init_script(script: collector) }
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def tap_button(text)
    expect(page).to have_button(text, disabled: false)
    sleep 0.4 # geste humain
    with_page { |pw| pw.get_by_role("button", name: text, exact: true).first.tap_point }
  end

  def screen = page.evaluate_script("document.querySelector('[data-testid=kiosk-screen]')?.dataset.screen")

  def note_screen(seen)
    seen << screen if seen.last != screen
  end

  # Défilement au doigt dans la zone du texte : événements tactiles réels (CDP) à la cadence d'un doigt, arrêt avant de
  # lever (sinon Chromium y voit un « fling »).
  def swipe_up_in(selector)
    with_page do |pw|
      box = pw.locator(selector).bounding_box
      x = box["x"] + (box["width"] / 2)
      y = box["y"] + box["height"] - 20
      cdp = pw.context.new_cdp_session(pw)
      touch = ->(type, points) { cdp.send_message("Input.dispatchTouchEvent", params: { type: type, touchPoints: points }) }
      touch.call("touchStart", [ { x: x, y: y } ])
      20.times do |i|
        touch.call("touchMove", [ { x: x, y: y - (8 * (i + 1)) } ])
        sleep 0.016
      end
      sleep 0.15
      touch.call("touchEnd", [])
      cdp.detach
    end
  end

  def control_sizes(selector)
    page.evaluate_script(<<~JS)
      (() => { const el = document.querySelector(#{selector.to_json}); const b = el.getBoundingClientRect();
        return [Math.round(b.height), Math.round(b.width), parseFloat(getComputedStyle(el).fontSize)]; })()
    JS
  end

  def active_testid = page.evaluate_script("document.activeElement?.dataset?.testid || document.activeElement?.closest('[data-testid]')?.dataset.testid")

  def capture(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    with_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/rgpd03-#{name}.png").to_s, scale: "css", animations: "disabled") }
  end

  def countdown = page.evaluate_script("document.querySelector('[data-testid=summary] ~ button')?.textContent.trim()")

  it "QR, Acme, en français, iPad paysage : mention et bouton sur le récapitulatif, panneau au doigt, Échap, 4 écrans" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- parcours entier, de l'arrivée au panneau refermé
    drive :ipad_landscape
    activate_kiosk(create(:kiosk, site: hall))
    expect(page).to have_css("[data-testid='entity-choice']")
    seen = []
    note_screen(seen)
    tap_button("Acme SA")
    tap_button("J'ai un rendez-vous")
    expect(page).to have_css("[data-testid='qr-scanner']")
    note_screen(seen)
    present_qr(with_tenant(acme) { QrToken.arrival(acme_invited, origin: "invitation") })
    expect(page).to have_css("[data-testid='identity-confirm']", text: "Marie C. ?") # décision 22h00 : étiquette seule, puis salutation
    tap_button("C'est bien moi")
    expect(page).to have_css("[data-testid='summary']", text: "Hôte Acme SA est prévenu·e")
    note_screen(seen)

    expect(page).to have_css("[data-testid='privacy-mention']", text: "Acme SA traite les données de votre visite.")
    expect(page).to have_no_css("[data-testid='privacy-panel']")
    expect(page).to have_no_css("[data-testid='privacy-notice']") # la bascule de l'identité n'est pas reprise ici
    height, width, font = control_sizes("[data-testid=privacy-open]")
    expect([ height >= 44, width >= 44, font >= 18 ]).to eq([ true, true, true ])
    expect(control_sizes("[data-testid=privacy-mention]").last).to be >= 18
    expect_accessible("récapitulatif pré-annoncé (mention de confidentialité)")
    capture("01-recapitulatif-mention")

    tap_button("Confidentialité")
    expect(page).to have_css("[data-testid='privacy-panel'][role='dialog'][aria-modal='true']")
    expect(find("[data-testid='privacy-panel-text']").text).to eq(acme_fr.strip)
    expect(page).to have_no_content(globex_fr)
    expect(active_testid).to eq("privacy-panel") # le focus est entré dans le panneau
    expect(control_sizes("[data-testid=privacy-panel-text]").last).to be >= 18
    expect(control_sizes("[data-testid=privacy-close]").first).to be >= 44
    expect_accessible("panneau de confidentialité ouvert")
    capture("02-panneau-ouvert")

    # Le texte long défile dans sa zone, au doigt ; la page, elle, ne défile pas.
    zone = "document.querySelector('[data-testid=privacy-panel-text]')"
    expect(page.evaluate_script("#{zone}.scrollHeight > #{zone}.clientHeight")).to be(true)
    expect(page.evaluate_script("document.documentElement.scrollHeight <= window.innerHeight + 1")).to be(true)
    before_scroll = page.evaluate_script("#{zone}.scrollTop")
    swipe_up_in("[data-testid=privacy-panel-text]")
    expect(page.evaluate_script("#{zone}.scrollTop")).to be > before_scroll

    # V2-5 : plus de compte à rebours ; « Terminer » sans chiffre, panneau ouvert ou non.
    expect(countdown).to eq("Terminer")

    page.driver.with_playwright_page { |pw| pw.keyboard.press("Escape") }
    expect(page).to have_no_css("[data-testid='privacy-panel']")
    expect(active_testid).to eq("privacy-open") # focus rendu au bouton
    note_screen(seen)
    expect(seen).to eq(%w[welcome expected summary]) # aucun écran de plus (≤ 4, choix de l'entité compris)
    expect(page).to have_css("[data-testid='summary']")
    expect(page.evaluate_script("window.__csp")).to eq([])
  end

  it "e-mail, Globex, en allemand, iPad portrait : texte de Globex seulement, Tab reste dans le panneau, Échap" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- parcours entier, de l'arrivée au panneau refermé
    drive :ipad_portrait
    activate_kiosk(create(:kiosk, site: hall))
    tap_button("Deutsch")
    tap_button("Globex SA")
    tap_button("Ich habe einen Termin")
    find_by_id("appointment-email").fill_in(with: "dirac@exemple.ch")
    tap_button("Bestätigen")
    expect(page).to have_css("[data-testid='identity-confirm']", text: "Paul D.?")
    tap_button("Ja, das bin ich")
    expect(page).to have_css("[data-testid='summary']", text: "Hôte Globex SA wurde über Ihre Ankunft informiert")
    expect(screen).to eq("summary")
    # Terme de la nLPD/DSG (« Bearbeitung ») harmonisé avec le panneau : « verarbeitet », jamais « bearbeitet ».
    expect(page).to have_css("[data-testid='privacy-mention']", text: "Globex SA verarbeitet die Daten Ihres Besuchs.")
    expect(find("[data-testid='privacy-summary']").text).not_to include("bearbeitet")
    expect(control_sizes("[data-testid=privacy-open]").first).to be >= 44

    tap_button("Datenschutz")
    expect(find("[data-testid='privacy-panel-text']").text).to eq(globex_de)
    expect(page).to have_no_content(acme_de)
    expect(page).to have_no_content("Acme SA")
    expect_accessible("panneau de confidentialité (portrait, DE)")
    capture("03-panneau-de-portrait")

    # Clavier : Tab parcourt la zone du texte et « Schliessen », puis revient dans le panneau (jamais derrière lui).
    stops = 4.times.map do
      page.driver.with_playwright_page { |pw| pw.keyboard.press("Tab") }
      active_testid
    end
    expect(stops).to eq(%w[privacy-panel-text privacy-close privacy-panel-text privacy-close])
    page.driver.with_playwright_page { |pw| pw.keyboard.press("Escape") }
    expect(page).to have_no_css("[data-testid='privacy-panel']")
    expect(active_testid).to eq("privacy-open")
    page.driver.with_playwright_page { |pw| pw.keyboard.press("Enter") } # rouvert au clavier
    expect(page).to have_css("[data-testid='privacy-panel']")
    click_button "Schliessen"
    expect(page).to have_no_css("[data-testid='privacy-panel']")
    expect(page.evaluate_script("window.__csp")).to eq([])
  end

  it "laisse le sans-rendez-vous inchangé : texte à l'identité, aucune mention ajoutée au récapitulatif" do
    drive :ipad_landscape
    map_groups!(acme)
    activate_kiosk(create(:kiosk, site: hall))
    tap_button("Acme SA")
    tap_button("Je n'ai pas de rendez-vous")
    tap_button("Visiteur")
    expect(page).to have_css("[data-screen=identity] [data-testid='privacy-notice']")
    tap_button("Confidentialité : comment vos données sont traitées")
    expect(find("[data-testid='privacy-text']").text).to eq(acme_fr.strip)
    fill_in "Prénom", with: "Ada"
    fill_in "Nom", with: "Lovelace"
    click_button "Continuer"
    fill_in "host-query", with: "Fav"
    click_button "David Favre"
    expect(page).to have_css("[data-testid='summary']")
    expect(page).to have_no_css("[data-testid='privacy-summary']")
    expect(page.evaluate_script("window.__csp")).to eq([])
  end
end
