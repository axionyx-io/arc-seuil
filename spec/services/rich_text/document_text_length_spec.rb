# Exigences couvertes : V2 point 16 (import PDF, limite du champ annoncée avant d'insérer), pc-M1 (revue de code 07h52).
# Le serveur compte le texte comme le client (visibleChars, app/frontend/lib/pdf_import/document.ts) : même fixture,
# même nombre (document.spec.ts la lit aussi).
require "rails_helper"

RSpec.describe RichText::Document, "#text_length" do
  let(:fixture) { JSON.parse(Rails.root.join("spec/fixtures/rich_text/char_count.json").read) }

  it "compte comme le client (visibleChars) : points de code, NFC, NUL effacé, 1 par donnée" do
    doc = described_class.parse(fixture.fetch("doc"), profile: fixture.fetch("profile"), context: fixture.fetch("context"))
    expect(doc.text_length).to eq(fixture.fetch("expected"))
  end
end
