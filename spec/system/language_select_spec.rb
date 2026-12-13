# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : §7.5-g
# Audit neutre du 26/11 : « Back-office : aucun choix de langue ; il suit le navigateur ». Le menu propose FR, DE, EN, et
# la langue choisie tient d'un écran à l'autre.
RSpec.describe "Back-office : choix de la langue", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, tenants: [ acme ])
    map_groups!(acme)
  end

  it "passe le back-office en allemand depuis le menu, et le garde après navigation" do
    sign_in_through_ui("b.keller")
    find("[data-testid='language-select']").select("DE")
    # Le choix recharge la page (/app?locale=de) : attendre la nouvelle adresse avant de lire la langue (course vue sur une
    # machine chargée, suite complète de la branche P5).
    expect(page).to have_current_path(/locale=de/, url: true, wait: 10)
    expect(page).to have_css("html[lang='de']", wait: 10)
    visit "/app#/visits"
    expect(page).to have_css("html[lang='de']")
    expect(find("[data-testid='language-select']").value).to eq("de")
  end
end
