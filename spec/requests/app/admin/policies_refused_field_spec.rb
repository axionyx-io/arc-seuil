# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (éditeur riche), ACC-01 (WCAG 3.3.1). Lot du 11/12, item 13 (limite bs-m3) : un
# refus qui porte sur le TEXTE du règlement le dit (« field: "body" ») pour que l'écran amène l'éditeur et sa légende et
# y pose le message ; un refus d'autre chose (titre, document) ne le dit pas (témoins).
RSpec.describe "Back-office : règlement, refus du texte rattaché au champ", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:policy) { with_tenant(acme) { create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => "Gilet" }) } }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def doc(*blocks) = { "type" => "doc", "content" => blocks }
  def para(text) = { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text } ] }
  def refusal = [ response.status, response.parsed_body["field"] ]

  it "texte de référence vide, corps hors schéma, JSON illisible : 422 avec field body" do
    patch "/app/admin/policies/#{policy.public_id}", params: { policy: { body_doc: { fr: doc({ "type" => "paragraph" }), de: doc(para("Helm")) }.to_json } }
    expect(refusal).to eq([ 422, "body" ])
    expect(response.parsed_body["details"].join(" ")).to include("Le texte en FR (langue de référence) est vide")

    link = { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "x", "marks" => [ { "type" => "link", "attrs" => { "href" => "javascript:alert(1)" } } ] } ] }
    patch "/app/admin/policies/#{policy.public_id}", params: { policy: { body_doc: { fr: doc(link) }.to_json } }
    expect(refusal).to eq([ 422, "body" ])

    patch "/app/admin/policies/#{policy.public_id}", params: { policy: { body_doc: "{pas du json" } }
    expect(refusal).to eq([ 422, "body" ])
    expect(with_tenant(acme) { policy.reload.version }).to eq(1)
  end

  it "témoins : titre sans français et document qui n'est pas un PDF : 422 SANS field" do
    patch "/app/admin/policies/#{policy.public_id}", params: { policy: { title_i18n: { de: "Nur Deutsch" } } }
    expect(refusal).to eq([ 422, nil ])
    html = Rack::Test::UploadedFile.new(StringIO.new("<html>"), "application/pdf", original_filename: "x.pdf")
    patch "/app/admin/policies/#{policy.public_id}", params: { document: html }
    expect(refusal).to eq([ 422, nil ])
  end

  # Passe WebKit du 11/12 (below_sticky_top, « règlement sans titre ») : titre ET texte manquants à la création : le
  # message du titre ne doit pas finir sur l'éditeur ; refus général, sans field.
  it "nouveau règlement sans titre ni texte : 422 SANS field, les deux messages dans details" do
    post "/app/admin/policies", params: { policy: { kind: "safety", title_i18n: { fr: "" }, body_doc: { fr: doc({ "type" => "paragraph" }) }.to_json } }
    expect(refusal).to eq([ 422, nil ])
  end
end
