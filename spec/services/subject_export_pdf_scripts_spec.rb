# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : RGPD-04 (export des données d'une personne, PDF lisible à côté du JSON). Lot du 11/12, item 1
# (relevé d'Axionyx) : DejaVu seule imprimait « ? » pour un nom chinois et l'arabe en lettres isolées, de gauche à
# droite. Passage à PdfFonts et BidiText, comme la liste d'urgence. Contre-épreuve : sur 14b9cc34, ces exemples échouent.
RSpec.describe SubjectExportPdf do
  def data(first_name, last_name, company: "Acme SA")
    { tenant: "Acme SA", generated_at: "2026-12-11T08:00:00+01:00",
      identity: { first_name: first_name, last_name: last_name, company: company },
      visits: [], check_ins: [], signatures: [], questionnaires: [], tasks: [] }
  end

  def render(payload) = I18n.with_locale(:fr) { described_class.new(payload).render }

  def text(pdf) = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n")

  it "imprime un nom chinois tel quel, sans « ? » ni signalement" do
    printed = text(render(data("小明", "王", company: "中国")))
    expect(printed).to include("Prénom : 小明", "Nom : 王", "中国")
    expect(printed).not_to include("?")
    expect(printed).not_to include(I18n.t("subject_export_pdf.missing_glyphs", locale: :fr)[0, 30])
  end

  it "imprime l'arabe lié et l'hébreu de droite à gauche" do
    printed = text(render(data("عربي", "עברית")))
    # عربي : ع initiale, ر finale, ب initiale, ي finale, en ordre visuel (lecture de droite à gauche).
    expect(printed).to include("ﻲﺑﺮﻋ")
    expect(printed).not_to match(/[آ-ي]/) # aucune lettre arabe isolée
    expect(printed).to include("תירבע") # hébreu en ordre visuel
    expect(printed).not_to include("עברית")
  end

  it "signale en tête un caractère qu'aucune police ne contient, y compris dans une clé propre à l'entité" do
    payload = data("Marie", "Curie").merge(questionnaires: [ { answers: { "\u{13000}" => "oui" } } ])
    printed = text(render(payload))
    expect(printed.gsub(/\s+/, " ")).to include(I18n.t("subject_export_pdf.missing_glyphs", locale: :fr)[0, 30])
  end
end
