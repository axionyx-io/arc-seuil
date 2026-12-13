# frozen_string_literal: true

require "rails_helper"

# Passe Safari du back-office le plus utilisé (GO d'Axionyx du 28/11 12h55, lot C), dans le moteur WebKit de Playwright,
# en iPad paysage 1024×768 et portrait 768×1024 (poste d'accueil sur tablette), préférence du système claire ET sombre :
# connexion avec double authentification (enrôlement : QR, code, codes de secours), registre, « Sur site », visites
# (liste, nouvelle visite avec date et heure saisies, fiche), urgence (exercice lancé par appui maintenu au doigt, appel
# nominal, fin de l'exercice), puis la copie hors ligne chiffrée de la liste d'urgence (service worker, CacheStorage,
# WebCrypto). À chaque écran : aucun débordement horizontal, cibles ≥ 44 px, contrôles principaux visibles sans défiler,
# aucune erreur de console ni réponse HTTP en erreur, WCAG 2.1 AA (axe-core), capture tmp/recette/captures/webkit-bo-*.png.
# Exigences couvertes : SECU-03, SECU-08, REC-01, REC-02, VIS-01, URG-01, URG-02, URG-03, URG-04, URG-05, DISP-03, CDC §7.5.
RSpec.describe "Passe Safari (WebKit) : back-office le plus utilisé", :midday, :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme, two_factor_required: true) }
  let(:zone) { Time.find_zone("Europe/Zurich") }
  let!(:site) do
    create(:site, name: "Acme — siège", tenants: [ acme ],
                  assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking nord" } } ])
  end

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      host = create(:user, name: "Paul Langevin")
      visit = create(:visit, site: site, scheduled_at: zone.now.change(hour: 9), status: "arrived", host_user: host,
                             visitor_type: VisitorType.find_by!(key: "visitor"))
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: zone.now.change(hour: 9, min: 5))
      later = create(:visit, site: site, scheduled_at: zone.now.change(hour: 15), host_user: host, visitor_type: VisitorType.find_by!(key: "visitor"))
      create(:visit_visitor, visit: later, visitor: create(:visitor, first_name: "Lise", last_name: "Meitner", company: "Fission GmbH"))
    end
  end

  attr_accessor :prefix

  def check!(name, visible: [])
    check_webkit_screen!("bo-#{prefix}-#{name}", visible: visible)
    webkit_accessible!("webkit back-office #{prefix}-#{name}")
  end

  def go(route, ready)
    visit "/app#/#{route}"
    expect(page).to have_css(ready)
  end

  # Connexion d'Anne Martin (réception) avec la double authentification imposée par l'entité : enrôlement complet.
  def sign_in_with_two_factor!
    visit "/app"
    expect(page).to have_field("Identifiant")
    check!("00-connexion", visible: [ "form [type=submit]" ])
    fill_in "Identifiant", with: "a.martin"
    fill_in "Mot de passe", with: SignInHelpers::FAKE_PASSWORDS.fetch("acme")
    finger_tap("Continuer")
    expect(page).to have_css("h1", text: "Double authentification")
    expect(page).to have_css("img[data-testid='totp-qr']")
    check!("01-2fa-enrolement", visible: [ "img[data-testid='totp-qr']" ])
    secret = find("[data-testid='totp-secret']")["data-secret"]
    fill_in "Code", with: ROTP::TOTP.new(secret).now
    finger_tap("Continuer")
    expect(page).to have_css("[data-testid='backup-codes'] [data-backup-code]", count: Authentication::Totp::BACKUP_CODES)
    check!("02-2fa-codes-secours")
    finger_tap("Continuer vers le back-office", role: "link")
    expect(page).to have_css("[data-testid='signed-in']", text: "Anne Martin")
    check!("03-accueil")
  end

  # Appui maintenu au doigt (1,8 s) : pointeur tactile, comme Safari iPad le produit (pas de geste « maintenir » tactile
  # dans WebKit de Playwright).
  def finger_hold(selector, ms)
    with_pw do |pw|
      pw.evaluate(<<~JS, arg: { selector: selector, ms: ms })
        async ({ selector, ms }) => {
          const el = document.querySelector(selector);
          const b = el.getBoundingClientRect();
          const opts = { bubbles: true, cancelable: true, composed: true, pointerId: 9, pointerType: "touch", isPrimary: true,
                         clientX: b.left + 20, clientY: b.top + 20 };
          el.dispatchEvent(new PointerEvent("pointerdown", { ...opts, buttons: 1 }));
          await new Promise((r) => setTimeout(r, ms));
          el.dispatchEvent(new PointerEvent("pointerup", { ...opts, buttons: 0 }));
        }
      JS
    end
  end

  { ipad_webkit_landscape: "paysage", ipad_webkit_portrait: "portrait" }.each do |driver, orientation|
    %w[light dark].each do |scheme|
      it "#{orientation}, système #{scheme == 'light' ? 'clair' : 'sombre'} : connexion 2FA, registre, sur site, visites, exercice d'évacuation" do
        driven_by driver
        color_scheme!(scheme)
        watch_console!
        self.prefix = "#{orientation}-#{scheme}"
        sign_in_with_two_factor!

        go("registry", "[data-testid='registry-rows']")
        expect(page).to have_css("[data-testid='registry-rows'] tr", text: "Marie Curie")
        check!("04-registre")

        go("presence", "[data-testid='presence-rows']")
        expect(page).to have_css("[data-testid='presence-rows']", text: "Marie Curie")
        check!("05-sur-site")

        go("visits", "[data-testid='visits']")
        expect(page).to have_css("[data-testid='visits']", text: "Meitner")
        check!("06-visites")
        go("visits/new", "[data-testid='visitors']")
        fill_in "Choisir l'hôte (3 lettres au moins)", with: "Fav"
        finger_tap("David Favre")
        fill_in "Date", with: 2.days.from_now.to_date.iso8601
        fill_in "Motif", with: "Audit qualité"
        within("[data-testid='visitors']") do
          find("input[aria-label='Prénom']").fill_in(with: "Emmy")
          find("input[aria-label='Nom']").fill_in(with: "Noether")
        end
        check!("07-nouvelle-visite")
        finger_tap("Enregistrer la visite")
        expect(page).to have_css("[data-testid='visits']", text: "Noether")
        created = with_tenant(acme) { Visit.order(:id).last }
        expect(created.scheduled_at.in_time_zone(zone).to_date).to eq(2.days.from_now.in_time_zone(zone).to_date)
        go("visits/#{created.public_id}", "[data-testid='when']")
        expect(page).to have_content("Emmy Noether")
        check!("08-fiche-visite")

        go("emergency", "[data-testid='emergency-rows']")
        expect(page).to have_css("[data-testid='emergency-rows']", text: "Marie Curie")
        expect(page).to have_checked_field("Exercice (pas une alarme réelle)")
        check!("09-urgence", visible: [ "[data-testid='hold-button']" ])
        finger_hold("[data-testid='hold-button']", 400)
        expect(page).to have_no_css("[data-testid='banner-drill']")
        finger_hold("[data-testid='hold-button']", 1800)
        expect(page).to have_css("[data-testid='banner-drill']", text: "EXERCICE")
        check!("10-exercice-ouvert")
        evacuation = with_tenant(acme) { Evacuation.sole }
        go("evacuations/#{evacuation.public_id}/roll-call?point=parking", "[data-testid='roll-call-counters']")
        row = "[data-check-in='#{with_tenant(acme) { CheckIn.sole.public_id }}']"
        check!("11-appel-nominal")
        with_pw { |pw| pw.locator("#{row} button").first.tap_point }
        expect(page).to have_css("#{row}[data-state='safe']", text: "Parking nord")
        expect(page).to have_css("[data-testid='safe-count']", text: "1").and have_css("[data-testid='missing-count']", text: "0")
        check!("12-appel-marque")
        go("emergency", "[data-testid='banner-drill']")
        accept_confirm { finger_tap("Terminer l'évacuation") }
        expect(page).to have_no_css("[data-testid='banner-drill']")
        expect(with_tenant(acme) { evacuation.reload.ended_at }).to be_present
        check!("13-exercice-termine")
      end
    end
  end

  # Copie hors ligne de la liste d'urgence (URG-05, DISP-03) : chiffrée côté page (WebCrypto), rangée dans CacheStorage,
  # servie hors ligne par le service worker de /app, effacée à la déconnexion.
  it "paysage : la liste d'urgence chiffrée reste consultable hors ligne, puis s'efface à la déconnexion" do
    driven_by :ipad_webkit_landscape
    acme.update!(two_factor_required: false)
    # :midday place le serveur à 12 h (Zurich) ; la page juge l'échéance de la copie (12 h + 8 h) à sa propre horloge :
    # sans elle, l'exemple échouait chaque soir après 20 h réelles (copie aussitôt effacée).
    browser_clock_at_server_time!
    watch_console!
    self.prefix = "paysage-light-hors-ligne"
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    cached = []
    20.times do
      cached = with_pw { |pw| pw.evaluate("async () => { const out = []; for (const n of await caches.keys()) { if (!n.startsWith('seuil-emergency')) continue; const c = await caches.open(n); for (const r of await c.keys()) out.push(new URL(r.url).pathname + new URL(r.url).search); } return out; }") }
      break if cached.any?

      sleep 0.5
    end
    expect(cached).to eq([ "/app/emergency.pdf?site=#{site.public_id}" ])
    plain = with_pw { |pw| pw.evaluate("async () => { for (const n of await caches.keys()) { if (!n.startsWith('seuil-emergency')) continue; const c = await caches.open(n); const [r] = await c.keys(); if (r) return (await (await c.match(r)).text()).startsWith('%PDF'); } return null; }") }
    expect(plain).to be(false)
    with_pw do |pw|
      pw.context.set_offline(true)
      pw.reload
    end
    expect(page).to have_css("[data-testid='offline-emergency'] a.pdf", text: "Acme")
    clear_console_errors! # hors ligne, les requêtes refusées par le réseau coupé sont attendues
    check!("01-hors-ligne")
    with_pw { |pw| pw.context.set_offline(false) }
    visit "/app"
    find("[data-testid='account-menu']").click
    click_button "Se déconnecter"
    expect(page).to have_button("Continuer")
    expect(with_pw { |pw| pw.evaluate("async () => (await caches.keys()).filter((n) => n.startsWith('seuil-emergency')).length") }).to eq(0)
  ensure
    with_pw { |pw| pw.context.set_offline(false) }
  end
end
