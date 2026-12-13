# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-02, §7.5-c (audit neutre du 26/11, langues : l'attribut de langue de la page de la borne
# restait « fr » en allemand et en anglais ; lecteurs d'écran et césure en dépendent). Il suit la langue choisie, et le
# choix de langue lui-même est nommé dans cette langue.
RSpec.describe "Kiosque : langue de la page", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { with_tenant(acme) { VisitorType.install_defaults! } }

  it "met à jour l'attribut lang de la page et le nom du sélecteur de langue" do
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css("[data-testid='action-choice']")
    expect(page).to have_css("html[lang='fr']", visible: :all)
    click_button "English"
    expect(page).to have_css("html[lang='en']", visible: :all)
    expect(page).to have_css("nav.lang[aria-label='Language']")
    click_button "Deutsch"
    expect(page).to have_css("html[lang='de']", visible: :all)
    expect(page).to have_css("nav.lang[aria-label='Sprache']")
  end
end
