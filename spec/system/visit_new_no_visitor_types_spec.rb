# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-01 (pré-annonce), ADM-04 (types de visiteurs), §7.5 (WCAG 2.1 AA). Installation à blanc,
# constat c : au premier lancement d'une installation neuve, aucun type de visiteur n'existe et
# « Nouvelle visite » présentait un choix de type vide sans rien dire. L'écran le dit ; le lien vers l'écran des types
# n'apparaît que pour qui peut les gérer (permission du serveur, settings.manage), jamais pour la réception. Un type
# d'une AUTRE entité ne compte pas.
RSpec.describe "Nouvelle visite sans type de visiteur : l'écran le dit (VIS-01, ADM-04)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:message) do
    "Aucun type de visiteur n'existe encore : la visite ne peut pas être enregistrée. " \
      "Un administrateur doit en créer un dans Administration › Types de visiteurs."
  end

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(globex) { create(:visitor_type) } # l'autre entité en a un : il ne compte pas pour Acme
  end

  it "administrateur, aucun type : le message et le lien vers l'écran des types, qui mène à la création" do
    sign_in_through_ui("b.keller")
    visit "/app#/visits/new"
    notice = find("[data-testid='no-visitor-types'][role='status']", wait: 10)
    expect(notice).to have_text(message)
    expect(page).to have_no_css("[data-testid='visit-new'] form")
    expect_accessible("/visits/new (aucun type, administrateur)")
    notice.click_link("Créer un type de visiteur")
    expect(page).to have_current_path(%r{#/admin/visitor_types\z}, url: true)
    expect(page).to have_css("h1", text: "Types de visiteurs")
  end

  # Geste de relecture2 (09/12 23h25, réserve) : à 390 px le lien était écrasé à droite du texte en pastille étroite de
  # quatre lignes. Il passe SOUS le texte, sur une ligne, cible d'au moins 44 px, sans débordement de la page.
  it "administrateur à 390 px : le lien sous le texte, sur une ligne, cible d'au moins 44 px" do
    page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: 390, height: 844) }
    sign_in_through_ui("b.keller")
    visit "/app#/visits/new"
    find("[data-testid='no-visitor-types-link']", wait: 10)
    m = page.evaluate_script(<<~JS)
      (() => {
        const box = document.querySelector("[data-testid='no-visitor-types']").getBoundingClientRect();
        const text = document.querySelector("[data-testid='no-visitor-types'] p").getBoundingClientRect();
        const link = document.querySelector("[data-testid='no-visitor-types-link']");
        const r = link.getBoundingClientRect();
        const line = parseFloat(getComputedStyle(link).lineHeight) || parseFloat(getComputedStyle(link).fontSize) * 1.5;
        return { textBottom: text.bottom, textLeft: text.left, linkTop: r.top, linkLeft: r.left, linkRight: r.right,
                 linkHeight: r.height, line, boxRight: box.right, page: document.documentElement.scrollWidth, view: window.innerWidth };
      })()
    JS
    page.save_screenshot(Rails.root.join("tmp/recette/captures/nouvelle_visite_sans_type_390.png").to_s)
    expect(m["linkTop"]).to be >= m["textBottom"] - 1, "lien à côté du texte, pas dessous : #{m}"
    expect(m["linkLeft"]).to be_within(1).of(m["textLeft"]), "lien décalé du texte : #{m}"
    expect(m["linkHeight"]).to be >= 44
    expect(m["linkHeight"]).to be < 44 + m["line"], "lien sur plusieurs lignes : #{m}"
    expect(m["linkRight"]).to be <= m["boxRight"]
    expect(m["page"]).to be <= m["view"]
  end

  it "réception, aucun type : le même message, sans lien vers un écran qu'elle ne peut pas ouvrir" do
    sign_in_through_ui("a.martin")
    visit "/app#/visits/new"
    expect(page).to have_css("[data-testid='no-visitor-types'][role='status']", text: message, wait: 10)
    expect(page).to have_no_css("[data-testid='no-visitor-types-link']")
    expect(page).to have_no_link("Créer un type de visiteur")
    expect(page).to have_no_css("[data-testid='visit-new'] form")
    expect_accessible("/visits/new (aucun type, réception)")
  end

  it "un type existe : le formulaire habituel, sans le message" do
    with_tenant(acme) { create(:visitor_type) }
    sign_in_through_ui("a.martin")
    visit "/app#/visits/new"
    expect(page).to have_select("Type de visite", selected: "Visiteur", wait: 10)
    expect(page).to have_button("Enregistrer la visite")
    expect(page).to have_no_css("[data-testid='no-visitor-types']")
  end
end
