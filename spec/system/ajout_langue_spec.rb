# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-02 (CDC l. 292-293 : « ajout d'une langue par simple fichier de traduction ») ; audit de
# recette du 17/11. Lancée seulement avec SEUIL_LANGUE_AJOUTEE=1, dans un arbre jetable où config/locales/it.yml
# et app/frontend/locales/it.json ont été AJOUTÉS (copies du français, « language_name: Italiano »), sans autre
# modification : l'italien est alors proposé sur l'écran Entité, au kiosque, dans les types de visiteur et les règlements.
RSpec.describe "Ajout d'une langue par ses seuls fichiers de traduction (KIO-02)", :langue_ajoutee, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "propose l'italien sur l'écran Entité, au kiosque, dans les types de visiteur et les règlements" do
    expect(I18n.available_locales).to include(:it)
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Entité" }
    check "Italiano"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(acme.reload.locales).to include("it")

    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    visit "/app#/admin/visitor_types/#{type.public_id}"
    expect(page).to have_css("label", text: "(IT)", minimum: 1)
    policy = with_tenant(acme) { create(:policy) }
    visit "/app#/admin/policies/#{policy.public_id}"
    expect(page).to have_css("label", text: "(IT)", minimum: 1)

    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_button("Italiano")
    click_button "Italiano"
    expect(page).to have_css("button[lang='it'][aria-pressed='true']", text: "Italiano")
  end
end
