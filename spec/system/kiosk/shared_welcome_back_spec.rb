# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-01, KIO-02. (ordre d'Axionyx du 28/11, lot C ; relecture du guide illustré,
# capture 12) : sur l'ACCUEIL d'une borne de site partagé, après le choix de l'entreprise, un lien « Retour » nu, incongru
# pour un visiteur. Il dit ce qu'il fait : « Changer d'entreprise » (FR/DE/EN), et ramène au choix de l'entreprise ; une
# borne d'une seule entreprise n'en a pas.
RSpec.describe "Kiosque : accueil d'un site partagé sans « Retour » nu", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before { [ acme, globex ].each { |tenant| with_tenant(tenant) { VisitorType.install_defaults! } } }

  it "site partagé : « Changer d'entreprise » ramène au choix de l'entreprise, aucun « Retour » sur l'accueil" do
    activate_kiosk(create(:kiosk, site: create(:site, name: "Hall commun", tenants: [ acme, globex ])))
    click_button "Acme SA"
    expect(page).to have_css("[data-testid='action-choice']")
    expect(page).to have_no_button("Retour")
    click_button "Deutsch"
    expect(page).to have_button("Unternehmen wechseln")
    click_button "English"
    expect(page).to have_button("Change company")
    click_button "Français"
    click_button "Changer d'entreprise"
    expect(page).to have_css("[data-testid='entity-choice']")
  end

  it "site d'une seule entreprise : ni « Retour » ni « Changer d'entreprise » sur l'accueil" do
    activate_kiosk(create(:kiosk, site: create(:site, name: "Acme — siège", tenants: [ acme ])))
    expect(page).to have_css("[data-testid='action-choice']")
    expect(page).to have_no_button("Retour").and have_no_button("Changer d'entreprise")
  end
end
