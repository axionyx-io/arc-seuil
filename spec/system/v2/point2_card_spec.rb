# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, VIS-10, SEC-02, V2-2
# Point 2 de la fiche V2 (validé par Axionyx : « afficher sa fiche contact plutôt que : C'est bien vous ? Pour que s'il a
# changé d'entreprise il puisse le corriger »), plan rév. 4, de l'écran à l'effet, iPad paysage et portrait au doigt :
# « Je suis déjà venu·e » → e-mail → SA FICHE (e-mail masqué, phrase « vérifiées par l'accueil ») → entreprise corrigée →
# motif → hôte → récapitulatif ; la fiche n'a PAS changé, la visite porte l'entreprise déclarée ; à l'accueil (second exemple), le carnet
# montre « Corrections du visiteur (1) », avant → après ; « Appliquer à la fiche » écrit la fiche.
RSpec.describe "V2 point 2 : la fiche du contact au « déjà venu »", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:camille) do
    with_tenant(acme) do
      create(:visitor, first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil", email: "camille.exempla@exemple.ch",
                       salutation: "ms")
    end
  end

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      visit = create(:visit, site: site, visitor_type: VisitorType.find_by!(key: "visitor"), scheduled_at: 3.days.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: camille, status: "left")
      create(:check_in, visit: visit, visitor: camille, site: site, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour)
    end
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def tap_button(text)
    expect(page).to have_button(text, disabled: false)
    with_page { |pw| pw.get_by_role("button", name: text).first.tap_point }
  end

  def type_into(selector, text)
    with_page do |pw|
      pw.locator(selector).tap_point
      pw.keyboard.type(text, delay: 90)
    end
  end

  def retype(selector, text)
    with_page do |pw|
      pw.locator(selector).tap_point
      pw.keyboard.press("Control+A")
      pw.keyboard.type(text, delay: 90)
    end
  end

  { ipad_landscape: "1024", ipad_portrait: "820" }.each do |driver, width|
    it "fiche montrée, entreprise corrigée, fiche intacte, proposition appliquée à l'accueil (#{width} px)", :aggregate_failures do
      driven_by driver
      activate_kiosk(create(:kiosk, site: site))
      tap_button("Je suis déjà venu·e")
      type_into("#returning-email", "camille.exempla@exemple.ch")
      tap_button("Valider")
      expect(page).to have_css("[data-testid='returning-card']")
      expect(page).to have_field("Entreprise", with: "Exempla Conseil")
      expect(page).to have_field("E-mail", with: "")
      expect(page).to have_no_text("camille.exempla")
      expect(page).to have_css("[data-testid='returning-card-review']",
                               text: "Vos corrections seront vérifiées par l'accueil avant d'être enregistrées sur votre fiche.")
      page.save_screenshot(Rails.root.join("tmp/recette/captures/v2-point2-fiche-correction-#{width}.png").to_s)
      retype("#card-company", "Globex SA")
      tap_button("Continuer")
      tap_button("Visiteur")
      type_into("#host-query", "Fav")
      tap_button("David Favre")
      expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
      with_tenant(acme) do
        check_in = CheckIn.order(:id).last
        expect([ check_in.visitor, check_in.declared_company ]).to eq([ camille, "Globex SA" ])
        expect(camille.reload.company).to eq("Exempla Conseil")
        expect(VisitorCorrection.sole.proposed_changes).to eq("company" => [ "Exempla Conseil", "Globex SA" ])
      end
    end
  end

  it "accueil : « Corrections du visiteur (1) », avant → après, « Appliquer à la fiche » écrit la fiche" do
    driven_by :playwright
    with_tenant(acme) do
      create(:visitor_correction, visitor: camille, check_in: CheckIn.find_by!(visitor: camille),
                                  proposed_changes: { "company" => [ "Exempla Conseil", "Globex SA" ] })
    end
    sign_in_through_ui("a.martin")
    visit "/app#/visitors"
    click_button "Corrections du visiteur (1)"
    within("[data-testid='visitor-corrections']") do
      expect(page).to have_css("[data-field='company']", text: "Exempla Conseil → Globex SA")
      click_button "Appliquer à la fiche"
    end
    expect(page).to have_css("[data-testid='visitor-corrections-message']", text: "Fiche mise à jour : Entreprise.")
    expect(with_tenant(acme) { [ camille.reload.company, VisitorCorrection.count ] }).to eq([ "Globex SA", 0 ])
    expect_accessible("corrections du visiteur")
  end
end
