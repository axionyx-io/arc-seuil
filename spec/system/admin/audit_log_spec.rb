# frozen_string_literal: true

require "rails_helper"

# ADM-10 : l'administrateur consulte le journal de l'entité, filtre par famille d'actions et vérifie la chaîne.
RSpec.describe "Administration : journal d'audit (ADM-10)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "liste, filtre et vérifie le journal" do
    sign_in_through_ui("b.keller")
    click_link "Journal"
    # Libellé lisible, clé technique en infobulle (audit neutre du 26/11).
    expect(page).to have_css("[data-testid='audit-rows'] [title='session.tenant_selected']", text: "Entité choisie")
    select "Connexions — toutes les actions", from: "Action"
    expect(page).to have_css("[data-testid='audit-rows'] [title^='session.']")
    expect(page).to have_no_css("[data-testid='audit-rows'] code")
    click_button "Vérifier l'intégrité"
    expect(page).to have_css("[data-testid='chain']", text: "Journal intact")
  end
end
