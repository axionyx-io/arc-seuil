# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13 × V2-1 (décisions d'Axionyx du 02/12 23h35 et 23h44), URG-01. À l'écran « Urgence », une
# ligne d'employé déclaré du lot A (kind « staff », sans passage, sans heure d'arrivée ni numéro de badge) s'affiche sans
# erreur : heure « — », aucun numéro de badge.
RSpec.describe "Urgence : ligne d'employé déclaré sans heure ni badge (V2-13 × V2-1)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme, badge_mode: "number") }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
  end

  # Assemblage A+B+C (07/12) : l'arrivée d'un employé déclaré dit « déclaré·e sur le site » (texte du lot A, même qu'au
  # PDF), jamais une heure ; aucun numéro de badge.
  it "affiche la ligne avec « déclaré·e sur le site » pour l'heure et sans badge" do
    row = CrossTenant::Emergency::Row.new(tenant_name: "Acme SA", check_in_id: "staff-1", visitor_name: "Émile Gardien", company: "Logistique",
                                          host_name: nil, arrived_at: nil, left_at: nil, participants: 1, entrance: nil,
                                          mark_point: nil, marked_at: nil, marked_by: nil, kind: "staff", people: 1)
    allow(CrossTenant::Emergency).to receive(:roster).and_return([ row ])
    sign_in_through_ui("c.rossi")
    within("nav.sidebar") { click_link "Urgence" }
    line = find("table tr", text: "Émile Gardien")
    expect(line).to have_css("td", exact_text: "déclaré·e sur le site")
    expect(line).to have_no_css("[data-testid='emergency-badge-number']")
  end
end
