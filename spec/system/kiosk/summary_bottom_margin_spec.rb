# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-06, RGPD-03, CDC §7.5 (défaut visuel relevé par Axionyx le 29/11 à 01h24 ; décision de
# 01h42). Récapitulatif du visiteur pré-annoncé le plus long (lieu d'attente, consignes au maximum permis, QR de sortie,
# texte de fin, mention et bouton « Confidentialité », nom d'hôte long) : à l'ARRIVÉE sur l'écran, sans aucun
# défilement, « Terminer » est entièrement visible dans un pied de carte, 24 px au-dessus du bas de la carte, et la page
# ne défile pas ; le contenu au-dessus défile dans SA zone jusqu'à son dernier élément, au doigt (geste à cadence
# humaine, Chromium) et au clavier (Tab jusqu'à la zone, puis Fin) ; axe-core sans violation sérieuse. Tailles : iPad
# paysage 1024×768, avec la barre d'URL de Safari 1024×690, portrait réduit 768×950, iPad Air paysage 1180×820 ; en
# Chromium et en WebKit (exemple :webkit, bin/webkit-pass). Captures d'écran entier en allemand à 1024×768 et 1024×690.
RSpec.describe "Kiosque : « Terminer » toujours visible au récapitulatif pré-annoncé", :midday, :roles, type: :system do
  SIZES = { "1024x768" => [ 1024, 768 ], "1024x690" => [ 1024, 690 ], "768x950" => [ 768, 950 ], "1180x820" => [ 1180, 820 ] }.freeze # rubocop:disable RSpec/LeakyConstantDeclaration
  LONG_HOST = "Anne-Catherine de Montmollin-Vuilleumier" # rubocop:disable RSpec/LeakyConstantDeclaration

  let(:acme) { create(:tenant, :acme, locales: %w[fr de en]) }
  let(:site) { create(:site, name: "Acme SA — siège", tenants: [ acme ]) }
  let(:host) { with_tenant(acme) { create(:user, name: LONG_HOST) } }
  # Textes du site au plus long permis (500 caractères pour les consignes).
  let(:texts) do
    sentence = "Fotos und Videos sind in den Werkstätten verboten: Die Teile der Kundenmarken sind vertraulich. " \
               "Tragen Sie Ihren Badge sichtbar. Ihr WLAN-Zugang wurde Ihnen per E-Mail gesendet. "
    { "waiting_area" => { "de" => "Empfangslounge im Erdgeschoss, neben der Cafeteria", "fr" => "Salon d'accueil" },
      "instructions" => { "de" => (sentence * 3).first(500).strip, "fr" => "Consignes." },
      "farewell" => { "de" => "Danke für Ihren Besuch bei Acme SA — einen angenehmen Tag!", "fr" => "Bonne visite !" } }
  end
  let(:collector) do
    "window.__csp = []; document.addEventListener('securitypolicyviolation', (e) => window.__csp.push(e.violatedDirective));"
  end

  before do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true) # bandeau de démonstration compris, comme sur la pile
    map_groups!(acme)
    site.site_tenant_for(acme).update_settings!(texts: texts)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def invite!(last_name)
    with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: Time.current, host_user: host, visitor_type: VisitorType.find_by!(key: "visitor"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Greta", last_name: last_name, email: "#{last_name.downcase}@exemple.ch"))
    end
  end

  def arrive_in_german(last_name)
    visit "/kiosk"
    click_button "Deutsch"
    click_button "Ich habe einen Termin"
    invite!(last_name)
    identify_by_email("#{last_name.downcase}@exemple.ch", submit: "Bestätigen") # V2-3 : e-mail, plus le nom
    confirm_identity!("de") # V2-4 : salutation d'abord
    expect(page).to have_css("[data-testid='summary'] ~ button") # « Terminer », sous le contenu (avant comme après)
    expect(page).to have_css("[data-testid='privacy-open']")
  end

  # Tel qu'affiché à l'arrivée : défilement de la page, bouton entier dans la fenêtre et dans la carte, espace sous lui.
  def arrival_measure
    page.evaluate_script(<<~JS)
      (() => { const card = document.querySelector('.kiosk-choices'), button = document.querySelector('[data-testid=summary] ~ button');
        const zone = document.querySelector('[data-testid=summary]');
        const c = card.getBoundingClientRect(), b = button.getBoundingClientRect();
        // Entièrement visible : dans la fenêtre, dans la carte, hors de la zone qui défile (pied de carte).
        const z = zone.getBoundingClientRect();
        const shown = (el) => { const r = el.getBoundingClientRect();
          return r.top >= c.top && r.bottom <= c.bottom && r.bottom <= window.innerHeight && r.top >= 0 && r.top >= z.bottom - 1; };
        return { page_scrolls: document.documentElement.scrollHeight > window.innerHeight + 1,
                 button_visible: shown(button), privacy_visible: shown(document.querySelector('[data-testid=privacy-mention]')) &&
                                                                 shown(document.querySelector('[data-testid=privacy-open]')),
                 gap: Math.round(c.bottom - b.bottom), zone_scrolls: zone.scrollHeight > zone.clientHeight + 1,
                 hint: zone.dataset.more === 'true',
                 // QR de sortie entier, dans la fenêtre et dans la zone, au-dessus de la bande estompée du repère (32 px).
                 qr_clear: (() => { const q = document.querySelector('[data-testid=departure-qr]').getBoundingClientRect();
                   const band = zone.dataset.more === 'true' ? 32 : 0;
                   return q.top >= z.top - 0.5 && q.bottom <= z.bottom - band + 0.5 && q.bottom <= window.innerHeight && q.height > 100; })() }; })()
    JS
  end

  # Dernier élément de la zone (mention et bouton « Confidentialité ») entièrement visible dans la zone.
  def last_item_visible?
    page.evaluate_script(<<~JS)
      (() => { const zone = document.querySelector('[data-testid=summary]'); const last = zone.lastElementChild;
        const z = zone.getBoundingClientRect(), l = last.getBoundingClientRect();
        return l.bottom <= z.bottom + 1 && zone.scrollTop + zone.clientHeight >= zone.scrollHeight - 1; })()
    JS
  end

  def zone_top! = page.execute_script("document.querySelector('[data-testid=summary]').scrollTop = 0")

  # Geste du doigt dans la zone, à cadence humaine (CDP : Chromium seulement), arrêt avant de lever (pas de « fling »).
  def swipe_up_in_zone(times)
    with_page do |pw|
      box = pw.locator("[data-testid=summary]").bounding_box
      x = box["x"] + (box["width"] / 2)
      cdp = pw.context.new_cdp_session(pw)
      touch = ->(type, points) { cdp.send_message("Input.dispatchTouchEvent", params: { type: type, touchPoints: points }) }
      times.times do
        y = box["y"] + box["height"] - 10
        touch.call("touchStart", [ { x: x, y: y } ])
        20.times do |i|
          touch.call("touchMove", [ { x: x, y: y - (10 * (i + 1)) } ])
          sleep 0.016
        end
        sleep 0.15
        touch.call("touchEnd", [])
        sleep 0.3
      end
      cdp.detach
    end
  end

  # Clavier : Tab jusqu'à la zone (qui montre son focus), puis Fin.
  def keyboard_to_end
    zone_top!
    page.execute_script("document.activeElement?.blur(); document.body.tabIndex = -1; document.body.focus(); document.body.removeAttribute('tabindex')")
    reached = 15.times.any? do
      with_page { |pw| pw.keyboard.press("Tab") }
      page.evaluate_script("document.activeElement?.dataset?.testid") == "summary"
    end
    with_page { |pw| pw.keyboard.press("End") }
    sleep 0.4
    reached
  end

  def capture(engine, name)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    with_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/k4d-#{engine}-de-#{name}.png").to_s) }
  end

  def journey(engine, finger:)
    with_page { |pw| pw.context.add_init_script(script: collector) }
    activate_kiosk(create(:kiosk, site: site))
    names = %w[Weber Wolff Wagner Walser]
    SIZES.each_with_index.map do |(name, (width, height)), index|
      with_page { |pw| pw.set_viewport_size(width: width, height: height) }
      arrive_in_german(names[index])
      arrival = arrival_measure
      capture(engine, name) if %w[1024x768 1024x690].include?(name)
      expect_accessible("récapitulatif pré-annoncé #{engine} #{name}") if index.zero?
      finger_ok = if finger && arrival["zone_scrolls"]
        zone_top!
        swipe_up_in_zone(4)
        last_item_visible?
      end
      keyboard_ok = keyboard_to_end && last_item_visible?
      hint_gone = page.evaluate_script("document.querySelector('[data-testid=summary]').dataset.more") == "false" # en bas : plus de repère
      [ name, arrival, finger_ok, keyboard_ok && hint_gone ]
    end
  end

  def expect_contract(results, finger:)
    puts "MESURES #{results.inspect}"
    verdicts = results.map do |name, arrival, finger_ok, keyboard_ok|
      [ name, !arrival["page_scrolls"] && arrival["button_visible"] && arrival["privacy_visible"] && arrival["gap"].between?(23, 26) &&
              arrival["hint"] == arrival["zone_scrolls"] && arrival["qr_clear"] &&
              keyboard_ok && (!finger || !arrival["zone_scrolls"] || finger_ok) ]
    end
    expect(verdicts).to eq(SIZES.keys.map { |name| [ name, true ] }), results.inspect
    expect(page.evaluate_script("window.__csp")).to eq([])
    short_summary_has_no_hint
  end

  # Récapitulatif court (textes français d'une ligne) : tout tient, aucun repère de défilement.
  def short_summary_has_no_hint
    with_page { |pw| pw.set_viewport_size(width: 1024, height: 768) }
    visit "/kiosk"
    click_button "Français"
    click_button "J'ai un rendez-vous"
    invite!("Court")
    identify_by_email("court@exemple.ch") # V2-3 : e-mail, plus le nom
    confirm_identity! # V2-4
    expect(page).to have_css("[data-testid='summary'][data-more='false']")
    expect(arrival_measure).to include("zone_scrolls" => false, "hint" => false, "privacy_visible" => true, "button_visible" => true)
  end

  it "garde « Terminer » entier, 24 px au-dessus du bas de la carte, et fait défiler le reste dans sa zone (Chromium)" do
    driven_by :ipad_landscape
    expect_contract(journey("chromium", finger: true), finger: true)
  end

  it "fait de même dans WebKit", :webkit do
    driven_by :ipad_webkit_landscape
    expect_contract(journey("webkit", finger: false), finger: false)
  end

  # Axionyx, 29/11 02h13, puis V2-5 (Axionyx 02/12 : plus de compte à rebours ; 5 min d'inactivité) : défiler les consignes
  # au clavier est un geste ; il remet à zéro le minuteur unique de 5 min (horloge simulée de la page), sans aucun chiffre.
  it "repousse le retour à l'accueil quand le visiteur fait défiler les consignes au clavier (Chromium)" do
    driven_by :ipad_landscape
    page.driver.with_playwright_page { |pw| pw.clock.install }
    activate_kiosk(create(:kiosk, site: site))
    with_page { |pw| pw.set_viewport_size(width: 1024, height: 768) }
    arrive_in_german("Weber")
    expect(find("[data-testid='summary-finish']").text).not_to match(/\d/)
    with_page { |pw| pw.clock.run_for(240_000) } # le visiteur lit le haut du récapitulatif
    page.execute_script("document.querySelector('[data-testid=summary]').focus()")
    with_page { |pw| pw.keyboard.press("End") } # il fait défiler les consignes
    sleep 1 # le défilement animé (horloge réelle du navigateur) se termine : ses évènements « scroll » sont des gestes
    with_page { |pw| pw.clock.run_for(240_000) } # 8 min depuis l'arrivée, 4 min depuis le geste
    expect(page).to have_css("[data-screen='summary']")
    expect(find("[data-testid='summary-finish']").text).not_to match(/\d/)
    with_page { |pw| pw.clock.run_for(62_000) } # puis 5 min sans geste : accueil
    expect(page).to have_css("[data-testid='action-choice']")
  end
end
