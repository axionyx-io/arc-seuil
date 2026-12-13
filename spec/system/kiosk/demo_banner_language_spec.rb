# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-02 (langue choisie à la borne), §7.5. Relecture du PDF du 28/11 (ligne 3.14, lot C) : le
# bandeau « DÉMONSTRATION — DONNÉES FICTIVES » restait en FRANÇAIS sur la borne passée en anglais ou en allemand (le
# back-office, lui, le traduit). Il suit la langue choisie à la borne, et revient au français à la remise à zéro ; le
# lien visiteur le rend dans la langue de sa page.
RSpec.describe "Bandeau de démonstration dans la langue choisie", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }

  before do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def banner = page.evaluate_script("document.querySelector('.seuil-demo-banner').textContent.trim()")

  it "borne : français, puis anglais, puis allemand, selon le bouton de langue" do
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css("[data-testid='action-choice']")
    expect(banner).to eq(I18n.t("demo.banner", locale: :fr))
    click_button "English"
    expect(page).to have_css("[data-testid='action-choice']", text: "What would you like to do?")
    expect(banner).to eq(I18n.t("demo.banner", locale: :en))
    click_button "Deutsch"
    expect(page).to have_css("[data-testid='action-choice']", text: "Was möchten Sie tun?")
    expect(banner).to eq(I18n.t("demo.banner", locale: :de))
  end

  it "lien visiteur : dans la langue de la page" do
    visit_record = with_tenant(acme) { create(:visit, site: site) }
    _, token = with_tenant(acme) { VisitLink.issue!(visit: visit_record, purpose: "sign") }
    visit "/visit/#{token}?locale=de"
    expect(page).to have_css(".seuil-demo-banner")
    expect(banner).to eq(I18n.t("demo.banner", locale: :de))
  end
end
