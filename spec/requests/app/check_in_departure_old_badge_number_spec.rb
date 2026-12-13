# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-04, V2-13. La règle du numéro de badge (CheckIn) ne
# s'applique que quand le numéro CHANGE : un ancien numéro hors règle déjà en base (« 12/3 », admis avant le 03/12) ne
# bloque jamais le départ du visiteur ni un autre enregistrement de son passage.
RSpec.describe "Départ avec un ancien numéro de badge hors règle (V2-13)", :midday, :roles do
  let(:acme) { create(:tenant, :acme, badge_mode: "number") }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:check_in) do
    with_tenant(acme) do
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      create(:check_in, visit: visit, site: site, arrived_at: 1.hour.ago).tap { |c| c.update_column(:badge_number, "12/3") } # rubocop:disable Rails/SkipsModelValidations
    end
  end

  before { map_groups!(acme) }

  it "enregistre le départ et garde l'ancien numéro" do
    sign_in("a.martin")
    post "/app/check_ins/#{check_in.public_id}/departure", as: :json
    expect(response).to have_http_status(:ok)
    expect(with_tenant(acme) { check_in.reload.attributes.slice("badge_number") }).to eq("badge_number" => "12/3")
    expect(with_tenant(acme) { check_in.left_at }).to be_present
  end
end
