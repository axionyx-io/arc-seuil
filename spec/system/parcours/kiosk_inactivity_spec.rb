# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-08 et KIO-06 (contredites par la V2), V2-5 (Axionyx 02/12, vocal 42 : « dans tout le système de
# tablette, on enlève le timer … Après cinq minutes … sans l'afficher et ça revient sur la page d'accueil » ; décision
# A10 d'Axionyx : « 5 min » = 5 min d'INACTIVITÉ). Un seul minuteur invisible de 300 s, compté depuis le dernier geste
# (toucher, défilement, clavier) ; aucun chiffre ne décompte à l'écran ; le récapitulatif (QR de sortie) et l'au revoir
# restent jusqu'à « Terminer » ou 5 min ; la saisie est effacée au retour. L'horloge de la page est avancée (horloge
# simulée de Playwright) : la vraie minute n'est pas attendue.
# Avant la V2 : retour à l'accueil après 60 s (KIO-08), « Terminer (15) » (KIO-06), au revoir 5 s.
RSpec.describe "Parcours : inactivité au kiosque (V2-5, KIO-08 révisée)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def clock = page.driver.with_playwright_page(&:clock)

  def start(driver = :ipad_landscape)
    driven_by driver
    code = create(:kiosk, site: site).issue_activation_code!
    page.driver.with_playwright_page { |pw| pw.clock.install }
    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"
  end

  it "garde la saisie 4 min 59 s sans geste, revient à l'accueil à 5 min et l'efface" do
    start
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"

    clock.run_for(61_000)
    expect(page).to have_field("Prénom", with: "Marie") # l'ancien retour à 60 s n'existe plus
    clock.run_for(238_000)
    expect(page).to have_field("Prénom", with: "Marie") # 4 min 59 s : la saisie reste

    clock.run_for(2_000)
    expect(page).to have_css("[data-testid='action-choice']") # 5 min 01 s : retour à l'accueil
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    expect(page).to have_field("Prénom", with: "") # la saisie précédente a été effacée
    expect(page).to have_field("Nom", with: "")
    expect(with_tenant(acme) { [ CheckIn.count, Visitor.count ] }).to eq([ 0, 0 ])
  end

  it "compte les 5 min depuis le DERNIER geste : un toucher ou un défilement sans action repart de zéro" do
    start
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    clock.run_for(240_000)
    page.driver.with_playwright_page { |pw| pw.mouse.wheel(0, 120) } # défilement seul
    clock.run_for(240_000)
    page.driver.with_playwright_page { |pw| pw.locator("h1").first.tap_point } # toucher sur le titre, aucune action
    clock.run_for(290_000)
    expect(page).to have_field("Prénom", with: "Marie") # 12 min 50 s après la saisie, 4 min 50 s après le dernier geste
    clock.run_for(12_000)
    expect(page).to have_css("[data-testid='action-choice']")
  end

  it "laisse le QR de sortie du récapitulatif à l'écran à 4 min 50 s, sans chiffre qui décompte, puis l'accueil à 5 min" do
    start
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    clock.run_for(1_000) # recherche d'hôte après 300 ms (horloge simulée)
    click_button "David Favre"
    expect(page).to have_css("[data-testid='summary']")
    expect(page).to have_css("[data-testid='departure-qr']")
    finish = find("[data-testid='summary-finish']")
    expect(finish.text).to eq("Terminer")
    clock.run_for(15_000)
    expect(page).to have_css("[data-testid='departure-qr']") # l'ancien retour à 15 s n'existe plus
    clock.run_for(275_000)
    expect(page).to have_css("[data-testid='departure-qr']") # 4 min 50 s
    expect(find("[data-testid='summary-finish']").text).not_to match(/\d/)
    expect(page.text).not_to match(/\(\d+\)|\d+\s*s\b/)
    clock.run_for(11_000)
    expect(page).to have_css("[data-testid='action-choice']")
  end

  it "garde l'au revoir du départ jusqu'à 5 min sans geste (l'ancien retour à 5 s n'existe plus)" do
    check_in = with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie")
      visit = create(:visit, site: site, status: "arrived")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site)
    end
    start(:ipad_camera)
    click_button "Je quitte le bâtiment"
    present_qr(with_tenant(acme) { QrToken.departure(check_in) })
    expect(page).to have_css("[data-testid='goodbye']")
    clock.run_for(10_000)
    expect(page).to have_css("[data-testid='goodbye']")
    clock.run_for(280_000)
    expect(page).to have_css("[data-testid='goodbye']") # 4 min 50 s
    expect(page.text).not_to match(/\(\d+\)/)
    clock.run_for(11_000)
    expect(page).to have_css("[data-testid='action-choice']")
  end
end
