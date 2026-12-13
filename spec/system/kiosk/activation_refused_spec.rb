# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-11
# Audit neutre du 26/11 : « un code d'activation refusé ne donne aucun message (le formulaire se recharge vide) ».
RSpec.describe "Kiosque : code d'activation refusé", type: :system do
  let!(:kiosk) { create(:kiosk, site: create(:site, tenants: [ create(:tenant, :acme) ])) }

  it "dit que le code est invalide ou expiré, à l'écran" do
    kiosk.issue_activation_code!
    visit "/kiosk"
    fill_in "code", with: "ZZZZ-ZZZZ"
    click_button "Activer"
    expect(page).to have_css("[role='alert']", text: "Code invalide ou expiré.", visible: :visible)
  end
end
