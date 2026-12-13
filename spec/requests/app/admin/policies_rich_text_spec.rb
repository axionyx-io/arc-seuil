# frozen_string_literal: true

# Exigences couvertes : ADM-07, KIO-05, V2 point 15 (règlements dans l'éditeur type Word), ADR-0030 §5 (empreinte v2,
# versions signées jamais réécrites, P6).
require "rails_helper"

RSpec.describe "Back-office : règlement en contenu riche (V2 point 15)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  def doc(*blocks) = { "type" => "doc", "content" => blocks }
  def para(text, marks = nil) = { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text, "marks" => marks }.compact ] }
  def body(docs) = { policy: { kind: "internal", validity_days: 365, title_i18n: { fr: "Règlement" }, body_doc: docs.to_json } }

  it "crée une version rt1 depuis l'éditeur, la relit en document et la rend en page" do
    sign_in("b.keller")
    post "/app/admin/policies", params: body(fr: doc(para("Casque", [ { "type" => "bold" } ]), para("Merci")))
    expect(response).to have_http_status(:created)
    policy = response.parsed_body["policy"]
    expect(policy).to include("version" => 1, "body_format" => "rt1")
    expect(policy.dig("body_doc", "fr", "content", 0, "content", 0, "marks")).to eq([ { "type" => "bold" } ])
    expect(policy.dig("preview", "fr")).to include("<strong>Casque</strong>")
    expect(policy.dig("body_i18n", "fr")).to eq("Casque\n\nMerci")
  end

  it "réenregistre une version Markdown signée sans changer le texte : ni nouvelle version, ni nouvelle signature" do
    signed = with_tenant(acme) do
      create(:policy, kind: "internal", version: 1, active: true, body_i18n: { "fr" => "## Casque\nPort **obligatoire**" }).tap do |p|
        create(:signature, policy: p)
      end
    end
    sign_in("b.keller")
    get "/app/admin/policies/#{signed.public_id}"
    opened = response.parsed_body.dig("policy", "body_doc")
    expect(opened.dig("fr", "content", 0, "type")).to eq("heading")

    patch "/app/admin/policies/#{signed.public_id}", params: { policy: { body_doc: opened.to_json } }
    expect(response.parsed_body.dig("policy", "version")).to eq(1)
    expect(with_tenant(acme) { [ Policy.count, signed.reload.body_format, signed.content_sha256("fr") ] })
      .to eq([ 1, "markdown", Digest::SHA256.hexdigest(JSON.generate([ "internal", 1, "Règlement interne", "## Casque\nPort **obligatoire**", 365 ])) ])

    changed = opened.deep_dup
    changed["fr"]["content"] << para("Gilet orange")
    patch "/app/admin/policies/#{signed.public_id}", params: { policy: { body_doc: changed.to_json } }
    revised = response.parsed_body["policy"]
    expect(revised).to include("version" => 2, "body_format" => "rt1")
    expect(revised.dig("preview", "fr")).to include("Gilet orange")
  end

  it "refuse un corps hors schéma (lien javascript:, JSON illisible) sans rien écrire, avec une phrase" do
    sign_in("b.keller")
    link = { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "x", "marks" => [ { "type" => "link", "attrs" => { "href" => "javascript:alert(1)" } } ] } ] }
    post "/app/admin/policies", params: body(fr: doc(link))
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"]).to include(I18n.t("app.admin.rich_text_errors.bad_link", locale: :fr))

    post "/app/admin/policies", params: { policy: { kind: "internal", validity_days: 365, title_i18n: { fr: "R" }, body_doc: "{pas du json" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(with_tenant(acme) { Policy.count }).to eq(0)
  end

  it "convertit un fichier Markdown repris d'une autre solution en document pour l'éditeur" do
    sign_in("b.keller")
    post "/app/admin/rich_text/preview", params: { profile: "long", context: "policy", markdown: "## Accès\n- badge\n- casque" }, as: :json
    converted = response.parsed_body["doc"]
    expect(converted["content"].map { |n| n["type"] }).to eq(%w[heading bulletList])
  end
end
