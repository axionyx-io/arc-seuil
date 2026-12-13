# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-07, KIO-05
# Audit neutre du 26/11 : « joindre un PDF à un règlement crée une nouvelle version » (v1 → v2). C'est voulu pour une
# version DÉJÀ SIGNÉE (relecture b04 : une version signée ne se modifie jamais sur place, elle est la preuve des
# signatures) ; l'écran le dit désormais avant l'envoi. Une version jamais signée garde son numéro.
RSpec.describe "Administration : document joint à un règlement signé", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "prévient qu'un document joint à une version signée crée la version suivante" do
    policy = with_tenant(acme) do
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité du site" }).tap do |p|
        create(:signature, policy: p, visitor: create(:visitor))
      end
    end
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    expect(page).to have_css("[data-testid='signed-version-note']", text: "version 2")
  end
end
