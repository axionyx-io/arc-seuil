# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-14 : l'administrateur règle l'heure du rappel de la veille pour son entité sur un site, ou
# le désactive.
RSpec.describe "Réglage du rappel de la veille (VIS-14)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "règle l'heure du rappel du site, puis le désactive" do
    sign_in_through_ui("b.keller")
    click_link "Sites"
    click_link "Acme — siège"
    fill_in "Heure d'envoi du rappel (heure du site)", with: "18:30"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(site.site_tenant_for(acme).reload.site_settings.reminder_at).to eq("18:30")
    uncheck "Rappel par e-mail aux visiteurs la veille de leur visite"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(site.site_tenant_for(acme).reload.site_settings.reminder_enabled).to be(false)
  end

  # Exigences couvertes : REC-09 (marge de l'alerte à l'hôte réglée par l'administrateur).
  it "règle la marge de l'alerte à l'hôte (REC-09)" do
    sign_in_through_ui("b.keller")
    click_link "Sites"
    click_link "Acme — siège"
    fill_in "Marge avant l'alerte (minutes après la fin prévue)", with: "45"
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
    expect(site.site_tenant_for(acme).reload.site_settings.overstay_margin_min).to eq(45)
  end
end
