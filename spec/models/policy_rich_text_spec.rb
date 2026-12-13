# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : V2-15 (P6 textes existants convertis sans perte, signatures intactes), ADM-07, KIO-05,
# ADR-0030 §5 (version signée jamais réécrite, empreinte v1 inchangée, empreinte v2 pour le format rt1).
RSpec.describe Policy do # contenu riche (ADR-0030)
  let(:acme) { create(:tenant, :acme) }
  let(:rich_fr) do
    { "type" => "doc", "content" => [
      { "type" => "heading", "attrs" => { "level" => 1 }, "content" => [ { "type" => "text", "text" => "Sécurité" } ] },
      { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Casque ", "marks" => [ { "type" => "bold" } ] },
                                              { "type" => "text", "text" => "obligatoire chez " },
                                              { "type" => "variable", "attrs" => { "key" => "tenant.name" } } ] }
    ] }
  end

  around { |example| with_tenant(acme) { example.run } }

  it "garde intacte la signature d'une version Markdown d'avant la V2 : même empreinte qu'avant (formule v1)" do
    v1 = create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => "## Alarme\n\nSuivez les **issues**." })
    legacy = Digest::SHA256.hexdigest(JSON.generate([ "safety", 1, v1.title("fr"), v1.body("fr"), v1.validity_days ]))
    signature = create(:signature, policy: v1)
    expect(v1.content_sha256("fr")).to eq(legacy)
    expect(signature.reload).to be_intact
    expect(v1.body_format).to eq("markdown")
  end

  it "affiche une version Markdown par conversion à la lecture, sans jamais la réécrire" do
    v1 = create(:policy, version: 1, body_i18n: { "fr" => "Port du **badge**." })
    create(:signature, policy: v1)
    expect(v1.html("fr")).to include("<strong>badge</strong>")
    expect(v1.reload.body_doc_i18n).to be_nil
    expect { v1.update!(body_doc_i18n: { "fr" => rich_fr }) }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it "révise une version signée en une version rt1 (nouvelle signature demandée), l'ancienne intacte" do
    v1 = create(:policy, kind: "safety", version: 1, active: true)
    old_signature = create(:signature, policy: v1)
    v2 = v1.revise!(body_doc_i18n: { "fr" => rich_fr })
    expect(v2).to have_attributes(version: 2, body_format: "rt1", active: true)
    expect(v2.body("fr")).to eq("Sécurité\n\nCasque obligatoire chez") # variable vide sans espace orphelin (pi15-m2)
    expect(v2.html("fr", values: { "tenant.name" => "Acme SA" })).to include("<strong>Casque </strong>obligatoire chez <span class=\"rt-var\">Acme SA</span>")
    expect(old_signature.reload).to be_intact
    expect(v1.reload.body_format).to eq("markdown")
  end

  it "calcule l'empreinte v2 sur le document canonique et la vérifie après signature" do
    v1 = create(:policy, version: 1).revise!(body_doc_i18n: { "fr" => rich_fr })
    expect(v1.body_format).to eq("rt1")
    signature = create(:signature, policy: v1)
    expect(signature).to be_intact
    canonical = RichText::Document.parse(rich_fr, profile: :long, context: "policy").to_h
    expect(v1.content_sha256("fr")).to eq(Digest::SHA256.hexdigest(JSON.generate([ v1.kind, v1.version, v1.title("fr"), canonical, v1.validity_days, "rt1" ])))
    expect { v1.update!(body_doc_i18n: { "fr" => rich_fr.merge("content" => []) }) }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it "refuse un corps rt1 hors schéma ou portant une variable de visiteur (Qb)" do
    policy = create(:policy, version: 1)
    bad = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "variable", "attrs" => { "key" => "visitor.name" } } ] } ] }
    expect { policy.revise!(body_doc_i18n: { "fr" => bad }) }.to raise_error(RichText::Document::Invalid, /unknown_variable/)
    policy.body_format = "rt1"
    policy.body_doc_i18n = { "fr" => { "type" => "doc", "content" => [ { "type" => "script" } ] } }
    expect(policy).not_to be_valid
    expect(policy.errors[:body_doc_i18n]).not_to be_empty
  end

  it "rend le PDF du règlement rt1 avec sa mise en forme et sa variable" do
    policy = create(:policy, version: 1).revise!(body_doc_i18n: { "fr" => rich_fr })
    text = PDF::Reader.new(StringIO.new(PolicyPdf.new(policy, "fr").render)).pages.map(&:text).join(" ")
    expect(text).to include("Sécurité", "Casque", "obligatoire chez Acme")
  end
end
