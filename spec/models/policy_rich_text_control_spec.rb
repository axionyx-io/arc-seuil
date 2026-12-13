# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : V2-15 (P6, signatures intactes), ADM-07, ADM-13, KIO-05, ADR-0030 §5. Contrôle du code de
# f4c0cbd3 par Axionyx (02/12 18h18) : B1 langue vidée = absente (repli, jamais un règlement vide signé), M1
# ancienne voie body_i18n sur un règlement rt1, M2 site.name hors du contexte des règlements (Qb), m1 accolades
# littérales d'une version Markdown d'avant la V2.
RSpec.describe Policy do # contrôle du code, lot 3
  let(:acme) { create(:tenant, :acme) }
  let(:para) { ->(text) { { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text } ] } ] } } }
  let(:empty_doc) { { "type" => "doc", "content" => [ { "type" => "paragraph" } ] } }

  around { |example| with_tenant(acme) { example.run } }

  it "B1 : une langue vidée est absente ; le visiteur germanophone lit et signe le français" do
    policy = create(:policy, version: 1).revise!(body_doc_i18n: { "fr" => para.("Casque obligatoire."), "de" => empty_doc })
    expect(policy.body_doc_i18n.keys).to eq([ "fr" ])
    expect(policy.shown_locale("de")).to eq("fr")
    expect(policy.html("de")).to include("Casque obligatoire.")
    expect(policy.rich_document("de").to_h).to eq(policy.rich_document("fr").to_h) # l'empreinte porte le texte présenté
  end

  it "B1 : un document vide déjà enregistré n'est jamais présenté (repli sur la langue de référence)" do
    policy = create(:policy, version: 1).revise!(body_doc_i18n: { "fr" => para.("Casque obligatoire.") })
    policy.update_columns(body_doc_i18n: policy.body_doc_i18n.merge("de" => empty_doc)) # rubocop:disable Rails/SkipsModelValidations -- donnée d'avant le correctif
    expect(policy.shown_locale("de")).to eq("fr")
    expect(policy.html("de")).to include("Casque obligatoire.")
  end

  it "B1 : refuse un règlement sans aucun contenu, même si une autre langue est remplie" do
    policy = create(:policy, version: 1)
    expect { policy.revise!(body_doc_i18n: { "fr" => empty_doc }) }.to raise_error(ActiveRecord::RecordInvalid)
    expect { policy.revise!(body_doc_i18n: { "fr" => empty_doc, "de" => para.("Helm.") }) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(described_class.where(kind: policy.kind).count).to eq(1)
  end

  # Recontrôle 18h24 : un seul jugement « vide », tous les blancs Unicode et les invisibles (collage Word).
  [ "\u00A0", "\u2003", "\u3000", "\u200B", "\uFEFF", "\u200E", "\u200F", "\u3164", "\u00A0\u200B \t\uFEFF" ].each do |blank|
    it "B1 : une langue faite seulement de U+#{blank.codepoints.map { |c| format('%04X', c) }.join(' U+')} est absente (repli FR)" do
      doc = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => blank } ] },
                                              { "type" => "table", "content" => [ { "type" => "tableRow", "content" => [ { "type" => "tableCell", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => blank } ] } ] } ] } ] } ] }
      expect(RichText::Document.parse(doc, profile: :long, context: "policy")).to be_blank
      policy = create(:policy, version: 1).revise!(body_doc_i18n: { "fr" => para.("Casque obligatoire."), "de" => doc })
      expect(policy.body_doc_i18n.keys).to eq([ "fr" ])
      policy.update_columns(body_doc_i18n: policy.body_doc_i18n.merge("de" => doc)) # rubocop:disable Rails/SkipsModelValidations -- donnée d'avant le correctif
      expect(policy.shown_locale("de")).to eq("fr")
      expect { create(:policy, version: 1, kind: "privacy").revise!(body_doc_i18n: { "fr" => doc }) }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  it "le texte visible n'est pas vide : lettre entourée d'insécables, ou une pastille" do
    expect(RichText::Document.parse(para.("\u00A0Casque\u00A0"), profile: :long, context: "policy")).not_to be_blank
    chip = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "variable", "attrs" => { "key" => "tenant.name" } } ] } ] }
    expect(RichText::Document.parse(chip, profile: :long, context: "policy")).not_to be_blank
  end

  it "M1 : l'ancienne voie body_i18n sur un règlement rt1 change ce que voit le visiteur (une seule source)" do
    v1 = create(:policy, version: 1).revise!(body_doc_i18n: { "fr" => para.("Ancien texte."), "de" => para.("Alter Text.") })
    create(:signature, policy: v1)
    v2 = v1.revise!(body_i18n: { "fr" => "Nouveau **texte**.", "de" => "Alter Text." })
    expect(v2).to have_attributes(version: v1.version + 1, body_format: "rt1")
    expect(v2.html("fr")).to include("Nouveau <strong>texte</strong>.")
    expect(v2.html("de")).to include("Alter Text.")
    expect(v2.body("fr")).to eq("Nouveau texte.")
  end

  it "M1 : renvoyer le texte brut inchangé d'un règlement rt1 ne crée ni version ni signature à refaire" do
    v1 = create(:policy, version: 1).revise!(body_doc_i18n: { "fr" => para.("Casque obligatoire.") })
    create(:signature, policy: v1)
    expect(v1.revise!(body_i18n: v1.body_i18n)).to eq(v1)
    expect(described_class.where(kind: v1.kind).count).to eq(2)
  end

  it "M2 : site.name n'est pas une donnée des règlements (texte identique pour tous, Qb)" do
    doc = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "variable", "attrs" => { "key" => "site.name" } } ] } ] }
    expect(RichText::Schema.context_variables("policy")).to eq([ "tenant.name" ])
    expect { create(:policy, version: 1).revise!(body_doc_i18n: { "fr" => doc }) }.to raise_error(RichText::Document::Invalid, /site\.name/)
  end

  it "m1 : les accolades d'une version Markdown d'avant la V2 restent du texte, connues ou non" do
    v1 = create(:policy, version: 1, body_i18n: { "fr" => "Écrire {{tenant.name}} et {{visitor.name}} tels quels." })
    create(:signature, policy: v1)
    expect(v1.html("fr")).to include("Écrire {{tenant.name}} et {{visitor.name}} tels quels.")
    expect(v1.html("fr")).not_to include("rt-var")
    expect(PDF::Reader.new(StringIO.new(PolicyPdf.new(v1, "fr").render)).pages.map(&:text).join).to include("{{visitor.name}}")
  end
end
