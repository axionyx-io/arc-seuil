# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : CDC §7.5 (ergonomie, interface FR/DE/EN), VIS-13 (documents du lien visiteur).
# (ordre d'Axionyx du 28/11, lot C ; forme décidée par Axionyx le 28/11 à 13h5x) : un poste en anglais voyait
# « Choose File / No file chosen » sur une interface en français. Décision : les champs date et heure restent NATIFS
# (sélecteur du système, le meilleur sur iPad) et le navigateur les localise d'après <html lang>, qui suit la langue de
# l'utilisateur partout ; seul le champ fichier est remplacé (FileInput : champ natif masqué mais accessible, bouton et
# nom du fichier dans la langue de l'interface). Ici, un navigateur en-US sur une interface choisie en français :
# <html lang="fr">, aucun champ fichier natif visible, aucun texte anglais rendu par NOS gabarits (le texte propre au
# sélecteur de date du navigateur est hors périmètre).
RSpec.describe "Contrôles natifs dans la langue de l'interface (§7.5)", type: :system do
  def native_check_script = <<~JS
    Array.from(document.querySelectorAll("input[type=file]"))
      .filter((e) => { const r = e.getBoundingClientRect(); return r.width > 2 && r.height > 2 && getComputedStyle(e).visibility !== "hidden"; })
      .map((e) => `${e.type}#${e.id || e.name}`)
  JS
  def file_check_script = <<~JS
    Array.from(document.querySelectorAll("input[type=file]")).map((e) => {
      const box = e.closest(".file-input");
      return [e.id, box?.querySelector(".file-input__button")?.textContent.trim() ?? null, box?.querySelector(".file-input__name")?.textContent.trim() ?? null];
    })
  JS
  def browser_words = [ "Choose File", "No file chosen" ].freeze

  # Textes anglais de NOS gabarits (app.*, common.*) qui diffèrent du français : aucun ne doit paraître sur un écran en
  # français (15 caractères au moins, sans variable, pour ne viser que des phrases propres à la langue).
  def english_only_texts
    @english_only_texts ||= begin
      leaves = ->(hash, prefix = []) { hash.flat_map { |k, v| v.is_a?(Hash) ? leaves.(v, prefix + [ k ]) : [ [ prefix + [ k ], v ] ] } }
      en = leaves.(JSON.parse(Rails.root.join("app/frontend/locales/en.json").read).slice("app", "common")).to_h
      fr = leaves.(JSON.parse(Rails.root.join("app/frontend/locales/fr.json").read).slice("app", "common")).to_h
      en.filter_map { |key, text| text if text.is_a?(String) && text != fr[key] && text.length >= 15 && !text.match?(/[{|@<]/) }.uniq
    end
  end

  before { driven_by :playwright_en_us }

  # Navigateur en anglais : l'utilisateur choisit « Français » sur la page de connexion, comme sur un vrai poste.
  def sign_in_in_french(login)
    visit "/app"
    click_on "Français"
    sign_in_through_ui(login)
  end

  def settle
    expect(page).to have_css("main", wait: 15)
    page.driver.with_playwright_page { |pw| pw.wait_for_load_state(state: "networkidle") }
  end

  def inspect_view(name, offenders, files)
    natives = page.evaluate_script(native_check_script)
    offenders[name] = natives if natives.any?
    page.evaluate_script(file_check_script).each { |id, button, chosen| files["#{name} #{id}"] = [ button, chosen ] }
    text = page.evaluate_script("document.body.innerText")
    browser_words.each { |word| (offenders["#{name} (texte)"] ||= []) << word if text.include?(word) }
    if page.evaluate_script("document.documentElement.lang") == "fr"
      english = english_only_texts.select { |phrase| text.include?(phrase) }
      offenders["#{name} (anglais)"] = english.first(3) if english.any?
    else
      offenders["#{name} (lang)"] = [ page.evaluate_script("document.documentElement.lang") ]
    end
  end

  it "back-office : <html lang=fr>, aucun champ fichier natif visible ni texte anglais, sur chaque vue et fiche" do
    Seuil::Seeds::Demo.new.run
    sign_in_in_french("b.keller")
    offenders = {}
    files = {}
    BackOfficeViews::ALL.each do |route|
      visit "about:blank" # chargement complet : un simple changement d'ancre laisserait l'écran précédent un instant
      visit "/app#{route == '/' ? '' : "##{route}"}"
      settle
      inspect_view(route, offenders, files)
      next unless (prefix = BackOfficeViews::DETAILS[route])

      find("main a[href^='#{prefix}']:not([href$='/new'])", match: :first).click
      settle
      inspect_view("#{route}/:id", offenders, files)
    end
    expect(offenders).to eq({})
    expect(files.keys).to include(a_string_including("/visits/new visit-import"), a_string_including("/parcels parcel-label"),
                                  a_string_including("/admin/policies/new policy-markdown-file"), a_string_including("/visitors book-import-file"), a_string_including("/admin/sites/new theme-logo"))
    expect(files.values.uniq).to eq([ [ "Choisir un fichier", "Aucun fichier choisi" ] ])
  end

  it "garde les champs date et heure natifs, localisés par <html lang> qui suit la langue choisie en cours de session" do
    Seuil::Seeds::Demo.new.run
    sign_in_in_french("b.keller")
    visit "/app#/visits/new"
    settle
    expect(page.evaluate_script("document.documentElement.lang")).to eq("fr")
    expect(find_field("Date")[:type]).to eq("date")
    expect(find("#visit-time")[:type]).to eq("time")
    attach_file "Importer une liste (CSV ou Excel, 500 lignes au plus)", Rails.root.join("spec/fixtures/files/groupe.csv")
    expect(page).to have_css(".file-input__name", text: "groupe.csv")
    find("[data-testid='language-select']").select("DE")
    expect(page).to have_css("html[lang='de']", wait: 10)
    expect(page).to have_css(".file-input__button", text: "Datei auswählen")
  end

  # Le lien visiteur s'ouvre dans la langue GARDÉE pour le visiteur (ADM-13, fusion lot4/fix2-n ; avant : celle du
  # navigateur) : ici l'anglais, et le bouton du champ fichier est celui de l'INTERFACE (« Choose a file »), pas le
  # contrôle natif de Chromium (« Choose File »).
  it "lien visiteur : le dépôt d'un document a son bouton dans la langue de la page", :midday, :roles do
    acme = create(:tenant, :acme)
    site = create(:site, name: "Acme — siège", tenants: [ acme ])
    participation = with_tenant(acme) do
      VisitorType.install_defaults!
      type = VisitorType.find_by!(key: "contractor")
      type.update!(questionnaire: true, document_requests: [ { "key" => "assurance", "label_i18n" => { "fr" => "Attestation d'assurance" }, "required" => true } ])
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: 2.hours.from_now, host_user: create(:user, login: "x.hote", name: "Xavier Hôte"))
      create(:visit_visitor, visit: visit, locale: "en", visitor: create(:visitor, first_name: "Léa", last_name: "Monteuse", email: "lea@elec.example"))
    end
    token = with_tenant(acme) { VisitLink.issue!(visit: participation.visit, visitor: participation.visitor, purpose: "questionnaire", uses: 5) }.last
    visit "/visit/#{token}"
    expect(page).to have_field("Attestation d'assurance *")
    expect(page).to have_text("Pre-visit questionnaire")
    expect(page.evaluate_script("document.documentElement.lang")).to eq("en") # la langue de la page, celle du visiteur
    offenders = {}
    files = {}
    inspect_view("/visit", offenders, files)
    expect(offenders.except("/visit (lang)")).to eq({}) # page en anglais : le contrôle « texte anglais » ne s'applique pas
    expect(files.values).to eq([ [ "Choose a file", "No file selected" ] ])
  end

  it "aucune vue n'écrit un champ fichier natif hors du composant FileInput (dates et heures : natives, décision du 28/11)" do
    natives = Rails.root.glob("app/frontend/**/*.vue").reject { |f| f.basename.to_s == "FileInput.vue" }.flat_map do |file|
      file.read.scan(/type="file"/).map { "#{file.relative_path_from(Rails.root)} file" }
    end
    expect(natives).to eq([])
  end
end
