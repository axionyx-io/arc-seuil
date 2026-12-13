# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-07, V2 point 15. Geste réel du lot 3 sur 33b55792 (Axionyx, 03/12 00h51,
# mineur) : « Comparer » affichait la clé brute [tenant.name] d'une pastille de donnée. Il affiche le libellé de la
# pastille, avec son apparence, jamais la clé.
RSpec.describe "Règlements : Comparer montre une pastille de donnée par son libellé", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:para) { ->(content) { { "type" => "paragraph", "content" => content } } }
  let(:doc) { ->(*content) { { "fr" => { "type" => "doc", "content" => content } } } }

  let!(:v1) do
    with_tenant(acme) do
      create(:policy, kind: "safety", version: 1, active: false).tap do |p|
        p.update_columns(body_format: "rt1", body_doc_i18n: doc.(para.([ { "type" => "text", "text" => "Port du casque" } ]))) # rubocop:disable Rails/SkipsModelValidations -- version remplacée
      end
    end
  end

  before do
    with_tenant(acme) do
      create(:policy, kind: "safety", version: 2, active: true).update_columns( # rubocop:disable Rails/SkipsModelValidations -- version en vigueur
        body_format: "rt1",
        body_doc_i18n: doc.(para.([ { "type" => "text", "text" => "Port du casque chez " }, { "type" => "variable", "attrs" => { "key" => "tenant.name" } } ]))
      )
    end
    map_groups!(acme)
  end

  it "la version remplacée comparée à celle en vigueur : « Entité » en pastille, jamais [tenant.name]" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{v1.public_id}"
    within("[data-testid=policy-compare]") do
      expect(page).to have_css(".rt-var.rt-var-chip", text: "Entité")
      expect(page).to have_no_text("tenant.name")
    end
  end
end
