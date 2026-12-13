# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13, ADM-10. Un numéro de badge a au moins un chiffre, au
# plus 20 caractères, et seulement lettres sans accent, chiffres, point et tiret. Un nom tapé par erreur (« Marie Curie »)
# est REFUSÉ avant toute écriture et tout journal (422, message clair) ; la règle est portée par le modèle CheckIn.
RSpec.describe "Numéro de badge : format (V2-13)", :midday, :roles do
  let(:acme) { create(:tenant, :acme, badge_mode: "number") }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:check_in) do
    with_tenant(acme) do
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      create(:check_in, visit: visit, site: site, arrived_at: 1.hour.ago)
    end
  end

  before { map_groups!(acme) }

  def set_number(number) = patch("/app/check_ins/#{check_in.public_id}/badge_number", params: { badge_number: number }, as: :json)
  def journal = with_tenant(acme) { AuditEvent.where(action: "badge.number_set").count }

  it "accepte 1234, A-12 et B.7" do
    sign_in("a.martin")
    %w[1234 A-12 B.7].each do |number|
      set_number(number)
      expect(response).to have_http_status(:ok)
      expect(with_tenant(acme) { check_in.reload.badge_number }).to eq(number)
    end
    expect(journal).to eq(3)
  end

  it "refuse un nom, des lettres seules, plus de 20 caractères et « 12/3 », sans écrire ni journaliser", :aggregate_failures do
    sign_in("a.martin")
    [ "Marie Curie", "abc", "1" * 21, "12/3" ].each do |number|
      set_number(number)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["details"].join).to match(/chiffre|20/)
    end
    expect([ with_tenant(acme) { check_in.reload.badge_number }, journal ]).to eq([ nil, 0 ])
  end

  it "porte la règle dans le modèle" do
    with_tenant(acme) do
      expect(check_in.tap { |c| c.badge_number = "Marie Curie" }).not_to be_valid
      expect(check_in.tap { |c| c.badge_number = "A-12" }).to be_valid
    end
  end
end
