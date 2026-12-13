# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : responsable d'un groupe (KIO-10)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "safety", active: true)
    end
  end

  it "demande le nombre de participants, pas de règlement, et enregistre le groupe" do
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    click_button "Groupe"
    fill_in "Prénom", with: "Irène"
    fill_in "field-last_name", with: "Joliot"
    fill_in "Nombre de participants (vous compris)", with: "12"
    click_button "Continuer"
    fill_in "host-query", with: "Fav"
    click_button "David Favre"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre")
    expect(with_tenant(acme) { [ CheckIn.sole.visit.participants_count, Signature.count ] }).to eq([ 12, 0 ])
  end
end
