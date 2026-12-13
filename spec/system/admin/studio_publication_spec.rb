# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 E1 (la tablette simulée, le vrai kiosque, dans l'entité), V2-18 E1 à E4 et P6 (publier
# maintenant, programmer à une date et une heure du site, voir, modifier et annuler une programmation, état des
# tablettes), verdict maquette M4-M6 (validation du seul mode choisi, date + heure, confirmation qui dit ce qui part) ;
# verdict du geste lot 4 (02/12 21h06) : retour arrière à l'écran, tablette simulée jamais coupée, échec toujours dit.
RSpec.describe "Studio de la tablette : publication (V2-18)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:part) do
    Module.new do
      class << self
        attr_accessor :draft
      end
      def self.preview(_site_tenant) = { "title" => draft.to_s }
      def self.served_now(_site_tenant) = { "title" => "en service" }
      def self.freeze!(site_tenant) = preview(site_tenant)
      def self.serve(_part, _site_tenant) = {}
      def self.check(_site_tenant) = []
    end
  end

  before do
    part.draft = "v1"
    KioskPublication.register(:demo, part)
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  after { KioskPublication.unregister(:demo) }

  def open_studio
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    expect(page).to have_css("h1", text: "Studio de la tablette")
  end

  # M4 : un délai hors bornes est dit sans bloquer le changement de mode ; puis date + heure du site.
  def schedule_tomorrow_at(time)
    find("[data-testid='open-publish']").click
    tomorrow = (Time.current.in_time_zone("Europe/Zurich") + 1.day).to_date.iso8601
    within("dialog[open]") do
      choose "Dans … min"
      fill_in "Délai en minutes", with: "0"
      expect(page).to have_button("Programmer", disabled: true)
      expect(page).to have_content("Choisissez un délai de 1 à 1440 minutes.")
      choose "À une date et une heure"
      fill_in "Date (heure du site)", with: tomorrow
      fill_in "Heure (HH:MM, heure du site)", with: time
      click_button "Programmer"
    end
    tomorrow
  end

  it "montre le vrai kiosque dans la tablette simulée (iframe de même origine encadrable)" do
    open_studio
    frame = find("iframe.tablet-twin__screen", wait: 10)
    expect(frame[:src]).to include("/kiosk/design/")
    within_frame(frame) { expect(page).to have_css("#kiosk .kiosk-choice", minimum: 1, wait: 10) }
    expect_accessible("studio")
  end

  it "publie maintenant, programme demain 06:30 heure du site, puis annule avec une confirmation qui dit ce qui reste" do
    open_studio
    find("[data-testid='open-publish']").click
    within("dialog[open]") do
      expect(page).to have_content("Site Siège Acme : aucune tablette") # pluriel réel, jamais « tablette(s) »
      choose "Maintenant"
      click_button "Publier maintenant"
    end
    expect(page).to have_content("Version publiée : n°1")

    part.draft = "v2"
    refresh # une visite de la même adresse à fragment ne recharge pas la page
    tomorrow = schedule_tomorrow_at("06:30")
    expect(page).to have_css("[data-testid='scheduled-bar']", text: "version n°2")
    expected = Time.find_zone("Europe/Zurich").parse("#{tomorrow} 06:30")
    expect(with_tenant(acme) { KioskRelease.find_by!(state: "scheduled").publish_at }).to eq(expected)

    within("[data-testid='scheduled-bar']") { click_button "Annuler" }
    within("dialog[open]") do
      expect(page).to have_content("La version n°2 ne partira pas ; les tablettes gardent la version n°1.")
      click_button "Annuler la programmation"
    end
    expect(page).to have_no_css("[data-testid='scheduled-bar']")
    expect(with_tenant(acme) { KioskRelease.where(state: "cancelled").count }).to eq(1)
  end

  it "« Publier maintenant » du bandeau demande quelle version part quand le brouillon a changé (M6)" do
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil, at: 2.hours.from_now) }
    part.draft = "changé après la programmation"
    open_studio
    expect(page).to have_css("[data-testid='draft-changed']")
    within("[data-testid='scheduled-bar']") { click_button "Publier maintenant" }
    within("dialog[open]") do
      expect(page).to have_content("programmée AVANT vos derniers changements")
      click_button "Publier le brouillon actuel (remplace la n°1)"
    end
    expect(page).to have_content("Version publiée : n°2")
    expect(with_tenant(acme) { KioskRelease.find_by!(number: 2).part(:demo) }).to eq("title" => "changé après la programmation")
  end

  # Contrôle de code m6 : « Publier maintenant » remplace la version programmée et fait partir TOUS les changements
  # enregistrés, y compris ceux prévus pour plus tard ; l'écran le dit AVANT de confirmer.
  it "publier maintenant pendant une programmation : le dialogue dit, avant confirmation, que tout part et ce qui est remplacé" do
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil, at: 2.hours.from_now) }
    part.draft = "changement prévu plus tard"
    open_studio
    find("[data-testid='open-publish']").click
    within("dialog[open]") do
      choose "Maintenant"
      expect(page).to have_css("[data-testid='publish-existing']", text: "version n°1")
      expect(page).to have_css("[data-testid='publish-existing']", text: "TOUS vos changements enregistrés partent alors")
      click_button "Publier maintenant"
    end
    expect(page).to have_content("Version publiée : n°2")
    with_tenant(acme) do
      expect(KioskRelease.find_by!(number: 1).state).to eq("cancelled")
      expect(KioskRelease.find_by!(number: 2).part(:demo)).to eq("title" => "changement prévu plus tard")
    end
  end

  it "revient à une version précédente depuis l'historique, avec une confirmation qui dit ce qui se passe" do
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }
    part.draft = "v2"
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }
    open_studio
    find("[data-testid='history-toggle']").click
    within("[data-testid='history']") do
      expect(page).to have_css("tr[data-number='2']", text: "En vigueur")
      expect(page).to have_no_css("tr[data-number='2'] button") # la version en vigueur ne se « republie » pas
      within("tr[data-number='1']") { click_button "Revenir à cette version" }
    end
    within("dialog[open]") do
      expect(page).to have_content("La version n°1 est republiée maintenant, sous le n°3")
      expect(page).to have_content("Votre brouillon ne change pas")
      click_button "Revenir à la version n°1"
    end
    expect(page).to have_content("Retour à la version n°1 publié (n°3).")
    expect(page).to have_content("Version publiée : n°3")
    with_tenant(acme) { expect(KioskRelease.find_by!(number: 3).part(:demo)).to eq("title" => "v1") }
  end

  it "dit l'échec d'une action au lieu de ne rien faire (programmée déjà partie)" do
    release = with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil, at: 2.hours.from_now) }
    open_studio
    expect(page).to have_css("[data-testid='scheduled-bar']")
    with_tenant(acme) { release.update_columns(publish_at: 1.minute.ago) } # échue pendant que l'écran est ouvert
    within("[data-testid='scheduled-bar']") { click_button "Annuler" }
    within("dialog[open]") do
      expect(page).to have_content("aucune version n'est encore publiée") # jamais « n°— »
      click_button "Annuler la programmation"
    end
    expect(page).to have_css("[data-testid='studio-failure']", text: "cette programmation est déjà partie ou annulée")
    expect(page).to have_no_css("[data-testid='scheduled-bar']")
    expect(page).to have_content("Version publiée : n°1")
  end

  [ 390, 768, 1024, 1440 ].each do |width|
    it "garde la tablette simulée entière, sans défilement en largeur, à #{width} px" do
      page.current_window.resize_to(width, 900)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/studio" # menu replié sous 1024 : adresse directe
      expect(page).to have_css("h1", text: "Studio de la tablette")
      find("iframe.tablet-twin__screen", wait: 10)
      sleep 0.5 # mise à l'échelle après la mesure de la colonne (ResizeObserver)
      overflow = page.evaluate_script(<<~JS)
        (() => {
          const device = document.querySelector(".tablet-twin__device").getBoundingClientRect();
          const column = document.querySelector(".studio-twin").getBoundingClientRect();
          return { page: document.documentElement.scrollWidth - document.documentElement.clientWidth,
                   device: Math.round(device.right - column.right), right: Math.round(device.right - window.innerWidth) };
        })()
      JS
      expect(overflow["page"]).to eq(0)
      expect([ overflow["device"], overflow["right"] ]).to all(be <= 0) # l'iPad tient dans sa colonne et dans l'écran
    end
  end

  # Revue f3 (02/12 22h53) : l'écran OUVERT aussi : tableau des tablettes, historique, bandeau programmé et dialogue de
  # publication, mesurés à 768 et 390 (le tableau ne passe en cartes que sous 40rem).
  def overflowing
    page.evaluate_script(<<~JS)
      (() => {
        const vw = document.documentElement.clientWidth;
        const scrolls = (el) => { for (let p = el.parentElement; p; p = p.parentElement) { const o = getComputedStyle(p).overflowX; if (o === "auto" || o === "scroll") return true; } return false; };
        const all = [...document.querySelectorAll(".studio-kiosks__table, .studio-history, [data-testid='scheduled-bar'], [data-testid='scheduled-bar'] button, .studio-history button, dialog[open], dialog[open] button, dialog[open] input")]
          .filter((el) => el.getClientRects().length && !scrolls(el));
        const out = all
          .map((el) => [el.className || el.tagName, Math.round(el.getBoundingClientRect().right - vw), Math.round(el.getBoundingClientRect().left)])
          .filter(([, right, left]) => right > 0 || left < 0);
        return { page: document.documentElement.scrollWidth - document.documentElement.clientWidth, out, seen: all.length };
      })()
    JS
  end

  [ 768, 390 ].each do |width|
    it "à #{width} px, tableaux, historique, bandeau et dialogue ouverts restent dans l'écran" do
      with_tenant(acme) do
        create(:kiosk, :activated, site: site, name: "Tablette de l'accueil principal, bâtiment nord, rez-de-chaussée")
        st = site.site_tenant_for(acme)
        KioskPublication.publish!(st, author: nil)
        part.draft = "v2"
        KioskPublication.publish!(st, author: nil)
        part.draft = "v3"
        KioskPublication.publish!(st, author: nil, at: 3.hours.from_now)
      end
      page.current_window.resize_to(width, 900)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/studio"
      expect(page).to have_css("[data-testid='scheduled-bar']")
      find("button[aria-expanded]", text: "Détails des tablettes").click
      find("[data-testid='history-toggle']").click
      expect(page).to have_css("[data-testid='history'] tr[data-number]", minimum: 2)
      sleep 0.3
      measured = overflowing
      expect(measured["seen"]).to be >= 6 # tableaux, bandeau et leurs boutons réellement mesurés
      expect(measured.slice("page", "out")).to eq("page" => 0, "out" => [])
      find("[data-testid='open-publish']").click
      expect(page).to have_css("dialog[open]")
      within("dialog[open]") { choose "À une date et une heure" }
      expect(overflowing.slice("page", "out")).to eq("page" => 0, "out" => [])
    end
  end

  # Regeste f64f18b8 (remarque UX, Axionyx 23h51) : après un enregistrement, le Studio dit « Brouillon modifié — non
  # publié » ; après la publication, « identique à la version publiée n°X ».
  it "dit toujours si le brouillon est publié ou non" do
    with_tenant(acme) { KioskPublication.publish!(site.site_tenant_for(acme), author: nil) }
    open_studio
    expect(page).to have_css("[data-testid='draft-status']", text: "Brouillon identique à la version publiée n°1")
    part.draft = "couleur enregistrée"
    refresh
    expect(page).to have_css("[data-testid='draft-status']", text: "Brouillon modifié — non publié")
    find("[data-testid='open-publish']").click
    within("dialog[open]") do
      choose "Maintenant"
      click_button "Publier maintenant"
    end
    expect(page).to have_css("[data-testid='draft-status']", text: "Brouillon identique à la version publiée n°2")
  end

  # Contrat §8.1 et décision 23h03 (4) : plein écran de la tablette dans le PRODUIT, une seule sortie (barre + Échap),
  # « Masquer la tablette » caché, place d'onglet #studio-full-bar-slot présente ; recontrôle eae464db : page inerte
  # derrière, focus sur la sortie puis rendu au bouton.
  def enter_full(width)
    page.current_window.resize_to(width, 900)
    sign_in_through_ui("b.keller")
    visit "/app#/admin/studio"
    find("iframe.tablet-twin__screen", wait: 10)
    find("[data-testid='full-enter']").click
    expect(page).to have_css("[data-testid='full-bar']")
    sleep 0.5 # mise à l'échelle (ResizeObserver)
  end

  [ 1440, 390 ].each do |width|
    it "plein écran à #{width} px : une seule sortie, place d'onglet présente, tablette entière" do
      enter_full(width)
      expect(page).to have_css("#studio-full-bar-slot[data-slot='tab-full-bar']", visible: :all)
      expect(page).to have_no_css("[data-testid='full-enter']")
      expect(page).to have_button("Quitter le plein écran", count: 1).and have_no_button("Masquer la tablette")
      fit = page.evaluate_script(<<~JS)
        (() => { const d = document.querySelector(".tablet-twin__device").getBoundingClientRect();
                 const b = document.querySelector("[data-testid='full-bar']").getBoundingClientRect();
                 return { right: Math.round(d.right - document.documentElement.clientWidth), left: Math.round(d.left),
                          below_bar: d.top >= b.bottom - 1, page: document.documentElement.scrollWidth - document.documentElement.clientWidth }; })()
      JS
      expect(fit).to include("page" => 0, "below_bar" => true)
      expect([ fit["right"], -fit["left"] ]).to all(be <= 0)
      expect_accessible("studio plein écran")
    end

    it "plein écran à #{width} px : page inerte derrière, focus sur la sortie, Échap ressort et rend le focus" do
      enter_full(width)
      outside = page.evaluate_script(<<~JS)
        [...document.querySelectorAll("a[href], button, input, select, textarea, [tabindex]:not([tabindex='-1'])")]
          .filter((e) => !e.closest("#studio-twin") && !e.closest("[inert]") && e.getClientRects().length).map((e) => e.outerHTML.slice(0, 120))
      JS
      expect([ outside, page.evaluate_script("document.activeElement.dataset.testid") ]).to eq([ [], "full-exit" ])
      page.send_keys(:escape)
      expect(page).to have_no_css("[data-testid='full-bar']")
      expect([ page.evaluate_script("document.activeElement.dataset.testid"), page.evaluate_script("document.querySelectorAll('[inert]').length") ])
        .to eq([ "full-enter", 0 ])
    end

    # DECISIONS Axionyx 03/12 05h34 : intégré, le jumeau est un aperçu hors tabulation (« Aperçu de la tablette ») ; en
    # « Essayer la tablette », Tab entre dans la tablette avec un anneau visible, et Échap pressé DANS la tablette ressort.
    it "à #{width} px : aperçu hors tabulation, « Essayer la tablette » y fait entrer le focus, Échap ressort" do
      page.current_window.resize_to(width, 900)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/studio"
      frame = find("iframe.tablet-twin__screen[title='Aperçu de la tablette']", wait: 10)
      expect(frame["tabindex"]).to eq("-1")
      click_button "Essayer la tablette"
      expect(page.evaluate_script("document.activeElement.dataset.testid")).to eq("full-exit")
      focus = nil
      10.times do # la barre de sortie, puis l'orientation et la langue, puis la tablette
        page.send_keys(:tab)
        focus = page.evaluate_script(<<~JS)
          (() => { const e = document.activeElement; const s = getComputedStyle(e);
                   return [e.dataset.testid, s.outlineStyle !== "none" && parseFloat(s.outlineWidth) > 0]; })()
        JS
        break if focus.first == "twin-frame"
      end
      expect(focus.first).to eq("twin-frame")
      # Regeste clavier G 07/12 M1 : l'anneau est porté par la coque de l'iPad (jamais mise à l'échelle), pas par le cadre
      # réduit (≈ 1 px à 390) ; deux tons : clair contre la coque, --focus contre le fond de page, ≥ 3:1 chacun, ≥ 2 px.
      expect_visible_twin_ring
      page.execute_script("document.documentElement.dataset.theme = 'dark'") # thème sombre : #C9D6DE contre le fond sombre
      expect_visible_twin_ring
      page.execute_script("document.documentElement.dataset.theme = 'light'")
      within_frame(frame) { expect(page).to have_css("#kiosk .kiosk-screen", wait: 10) }
      page.driver.with_playwright_page { |pw| pw.frame_locator("iframe.tablet-twin__screen").locator("body").press("Escape") }
      expect(page).to have_no_css("[data-testid='full-bar']")
      expect(page.evaluate_script("document.activeElement.dataset.testid")).to eq("full-enter")
    end

    # Regeste clavier G 07/12 M3 : sous le routeur à ancre (#/…), un lien d'évitement « #id » changeait d'écran
    # (« Écran introuvable ») ; il déplace maintenant le focus sur sa cible, sans toucher à l'adresse.
    it "à #{width} px : « Aller au contenu » et « Aller à la tablette » posent le focus sans quitter le Studio" do
      page.current_window.resize_to(width, 900)
      sign_in_through_ui("b.keller")
      visit "/app#/admin/studio"
      find("iframe.tablet-twin__screen", wait: 10)
      [ [ "Aller au contenu", "main" ], [ "Aller à la tablette", "studio-twin" ] ].each do |text, target|
        link = find("a.skip", text: text, visible: :all)
        page.execute_script("arguments[0].focus()", link)
        page.send_keys(:enter)
        expect(page).to have_css("[data-testid='open-publish']")
        expect([ page.evaluate_script("location.hash"), page.evaluate_script("document.activeElement.id") ])
          .to eq([ "#/admin/studio", target ])
      end
    end

    # Mineur du contrôle de la coquille 4659ccb2 : sortie par le BOUTON aussi, focus rendu au bouton
    # qui a ouvert le plein écran.
    it "plein écran à #{width} px : « Quitter le plein écran » rend le focus au bouton qui l'a ouvert" do
      enter_full(width)
      click_button "Quitter le plein écran"
      expect(page).to have_no_css("[data-testid='full-bar']")
      expect([ page.evaluate_script("document.activeElement.dataset.testid"), page.evaluate_script("document.querySelectorAll('[inert]').length") ])
        .to eq([ "full-enter", 0 ])
    end
  end
end
