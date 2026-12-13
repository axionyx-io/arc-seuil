# frozen_string_literal: true

# Exigences couvertes : V2 point 15 (éditeur, images, aperçu vrai), ADR-0030, SECU (dépôt de fichiers, isolation).
require "rails_helper"

RSpec.describe "Back-office : contenu riche (V2 point 15)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:png) do
    bytes = Vips::Image.black(40, 20).add(200).cast(:uchar).write_to_buffer(".png")
    Rack::Test::UploadedFile.new(StringIO.new(bytes), "image/png", original_filename: "plan<script>.png")
  end
  let(:doc) do
    { type: "doc", content: [
      { type: "heading", attrs: { level: 1 }, content: [ { type: "text", text: "Bienvenue chez " }, { type: "variable", attrs: { key: "tenant.name" } } ] },
      { type: "paragraph", content: [ { type: "text", text: "Casque", marks: [ { type: "bold" } ] } ] }
    ] }
  end

  before { map_groups!(acme) }

  it "enregistre une image réencodée une seule fois par entité et la relit" do
    sign_in("b.keller")
    post "/app/admin/rich_text/assets", params: { image: png }
    expect(response).to have_http_status(:created)
    first = response.parsed_body["asset"]
    expect(first["sha256"]).to match(/\A\h{64}\z/)

    post "/app/admin/rich_text/assets", params: { image: png }
    expect(response.parsed_body.dig("asset", "asset")).to eq(first["asset"])
    expect(with_tenant(acme) { RichTextAsset.pluck(:filename) }).to eq([ "planscript.png" ])

    get first["url"]
    expect(response.media_type).to eq("image/png")
    expect(Digest::SHA256.hexdigest(response.body)).to eq(first["sha256"])
  end

  it "refuse un fichier qui n'est pas une image, d'après ses octets" do
    sign_in("b.keller")
    fake = Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4"), "image/png", original_filename: "x.png")
    post "/app/admin/rich_text/assets", params: { image: fake }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].first).to start_with("rich_text.image_")
  end

  it "rend l'aperçu vrai (page, e-mail, texte, PDF) avec le nom de l'entité, sans rien enregistrer" do
    sign_in("b.keller")
    post "/app/admin/rich_text/preview", params: { profile: "long", context: "policy", doc: doc }, as: :json
    body = response.parsed_body
    expect(body["html"]).to include(%(<h2 class="rt-h1">Bienvenue chez <span class="rt-var">#{acme.name}</span></h2>))
    expect(body["email"]).to include("<strong>Casque</strong>")
    expect(body["text"]).to include("Bienvenue chez #{acme.name}")
    expect(body["max"]).to eq(60_000)

    post "/app/admin/rich_text/preview", params: { profile: "long", context: "policy", doc: doc, format: "pdf" }, as: :json
    expect(PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join).to include("Casque")
  end

  it "refuse un document hors schéma ou une donnée hors contexte (Qb : pas de visiteur dans un règlement)" do
    sign_in("b.keller")
    hostile = { type: "doc", content: [ { type: "paragraph", content: [ { type: "variable", attrs: { key: "visitor.name" } } ] } ] }
    post "/app/admin/rich_text/preview", params: { profile: "long", context: "policy", doc: hostile }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"]).to include("rich_text.unknown_variable:visitor.name")
  end

  it "réserve l'éditeur à l'administrateur de l'entité" do
    sign_in("a.martin")
    post "/app/admin/rich_text/preview", params: { profile: "short", context: "privacy", doc: doc }, as: :json
    expect(response).to have_http_status(:forbidden)
  end
end
