# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17, V2 point 15 (bloc « Texte » : 280 caractères ; Axionyx 08/12 08h57). Contrat partagé avec
# app/frontend/lib/rich_text/char_limit.spec.ts : même fixture, même compte côté serveur et côté Studio (émoji = 1,
# é décomposé = 1, NUL ôté, donnée = sa balise, retour à la ligne = 1).
RSpec.describe KioskLayoutDocument, "#typed_length" do
  it "bloc « Texte » : compte la fixture partagée exactement comme le compteur du Studio" do
    fixture = JSON.parse(Rails.root.join("spec/fixtures/files/layout_text_count.json").read)
    expect(described_class.allocate.send(:typed_length, fixture["doc"])).to eq(fixture["typed"])
  end

  # Cas partagés avec le compteur du Studio (kn-m1 : jamais moins que RichText::Document).
  JSON.parse(Rails.root.join("spec/fixtures/files/layout_text_count.json").read)["texts"].each do |c|
    it "texte seul, comme le compteur du Studio : #{c['_']}" do
      node = { "type" => "text", "text" => c["text"] }
      expect(described_class.allocate.send(:typed_length, node)).to eq(c["typed"])
    end
  end

  # kn-m1 (revue de code de b409fb36, Axionyx 09/12 08:54Z) : 280 caractères saisis dont U+0958 = 281 en NFC. Refusé par
  # la longueur (jamais « Texte invalide »), seul ou avec une donnée ; 279 saisis + U+0958 = 280 : accepté.
  describe "U+0958 (NFC en fait deux) au plafond de 280" do
    def doc(text, data: false)
      content = [ { "type" => "text", "text" => text } ]
      content << { "type" => "variable", "attrs" => { "key" => "tenant.name" } } if data
      { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => content } ] }
    end

    def problems(text, data: false)
      block = { "id" => "text", "kind" => "text", "props" => {}, "text" => { "fr" => text }, "doc" => { "fr" => doc(text, data: data) } }
      described_class.allocate.send(:text_problems, block)
    end

    it "texte seul : 280 saisis (281 en NFC) refusés avec la phrase de longueur ; 279 saisis (280) acceptés" do
      expect(problems("\u0958" + ("a" * 279))).to eq([ "text_length:text:280" ])
      expect(KioskParts::Appearance.message("text_length:text:280")).to include("Texte trop long")
      expect(problems("\u0958" + ("a" * 278))).to eq([])
    end

    it "avec une donnée (comptée comme sa balise) : 281 en NFC refusé par la longueur, 280 accepté" do
      expect(problems("\u0958" + ("a" * 264), data: true)).to eq([ "text_length:text:280" ])
      expect(problems("\u0958" + ("a" * 263), data: true)).to eq([])
    end
  end

  # RichText::Document seul trop long (typed_length sous le plafond : jamais le cas au profil layout, défense) : la phrase
  # de longueur aussi.
  it "refus « trop long » de RichText::Document traduit en phrase de longueur" do
    allow(RichText::Document).to receive(:parse).and_raise(RichText::Document::Invalid.new([ "rich_text.too_long" ]))
    block = { "id" => "text", "kind" => "text", "props" => {}, "text" => { "fr" => "a" }, "doc" => { "fr" => doc_of("a") } }
    expect(described_class.allocate.send(:text_problems, block)).to eq([ "text_length:text:280" ])
  end

  def doc_of(text) = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text } ] } ] }
end
