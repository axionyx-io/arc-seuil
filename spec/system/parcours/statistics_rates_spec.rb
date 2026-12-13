# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-02 (taux de signature du règlement et taux de pré-annonce). Parcours : menu
# « Statistiques » → tuiles des taux, sur un jeu dont les taux sont connus d'avance : 4 arrivées, dont 3 de visites
# pré-annoncées (75 %) et 1 seule avec une signature valable du règlement (25 %).
RSpec.describe "Parcours : taux de pré-annonce et de signature (STA-02)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      type = VisitorType.install_defaults!.find { |candidate| candidate.key == "visitor" }
      host = create(:user, name: "David Favre")
      policy = create(:policy, kind: "safety", active: true)
      [ host, host, host, nil ].each_with_index do |creator, index|
        visit = create(:visit, site: site, visitor_type: type, host_user: host, created_by: creator, scheduled_at: 1.hour.ago, status: "arrived")
        visitor = create(:visitor, last_name: "Visiteur #{index}")
        check_in = create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago)
        create(:signature, visitor: visitor, policy: policy, check_in: check_in, signed_at: 1.hour.ago) if index.zero?
      end
    end
  end

  it "affiche 75 % de pré-annonce et 25 % de signature du règlement" do
    expect(with_tenant(acme) { VisitorType.find_by!(key: "visitor").screen?(:policy) }).to be(true) # le règlement est exigé
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Statistiques" }
    tiles = find("[data-testid='stat-tiles']")
    expect(tiles).to have_css(".tile", text: /75\s?%\s*Taux de pré-annonce/)
    expect(tiles).to have_css(".tile", text: /25\s?%\s*Taux de signature du règlement/)
  end
end
