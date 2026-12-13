# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17, V2 point 15 (bloc « Texte » riche), SECU (entrée validée côté serveur). G5 du bloc
# « Texte » : (1) « doc » n'est permis que sur un bloc « text » : un logo, une image ou un espace
# qui en porte un est refusé (422), même sans « text » ; (2) profil « layout » : 10 paragraphes au plus (les paragraphes
# vides ne comptent aucun caractère et passaient jusqu'à la taille maximale de la requête).
RSpec.describe "Mise en page de l'accueil : documents riches gardés par le serveur (G5 du bloc Texte)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }
  let(:paragraph) { { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Bonjour" } ] } }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def draft = (get("/app/admin/kiosk_layout", params: { site: site.public_id }) && response.parsed_body)

  def save(document)
    patch "/app/admin/kiosk_layout", params: { site: site.public_id, document: document, lock_version: nil }.to_json,
                                     headers: { "CONTENT_TYPE" => "application/json" }
  end

  %w[logo spacer].each do |kind|
    it "un bloc « #{kind} » qui porte « doc » (sans « text ») est refusé, rien d'enregistré" do
      document = draft["document"].deep_dup
      block = document["blocks"].find { |b| b["kind"] == kind } || { "id" => kind, "kind" => kind, "props" => {} }.tap do |b|
        document["blocks"] << b
        document["orientations"].each_value { |layout| layout["zones"]["main"] << b["id"] }
      end
      block["doc"] = { "fr" => { "type" => "doc", "content" => [ paragraph ] } }
      save(document)
      expect([ response.status, with_tenant(acme) { KioskLayout.count } ]).to eq([ 422, 0 ])
    end
  end

  it "profil layout : 10 paragraphes acceptés, 11 refusés (paragraphes vides compris)" do
    ok = { "type" => "doc", "content" => Array.new(10) { paragraph } }
    too_many = { "type" => "doc", "content" => [ paragraph ] + Array.new(10) { { "type" => "paragraph" } } }
    expect { RichText::Document.parse(ok, profile: "layout", context: "layout_text") }.not_to raise_error
    expect { RichText::Document.parse(too_many, profile: "layout", context: "layout_text") }
      .to raise_error(RichText::Document::Invalid) { |e| expect(e.message).to include("rich_text.too_many_blocks") }
  end
end
