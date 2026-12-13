# Fixture spec/fixtures/pdf_import/97_polices_standard.pdf (lot du 11/12, item 6) : les polices STANDARD du PDF
# (Helvetica, Times-Roman, Courier, en romain, gras et italique, puis Symbol et ZapfDingbats : Axionyx 12h06), NON
# incorporées (Prawn ne les embarque jamais : aucun FontFile dans le PDF). Lancé dans le conteneur web : bin/rails runner script/pdf_import/97_polices_standard.rb
require "prawn"

out = Rails.root.join("spec/fixtures/pdf_import/97_polices_standard.pdf").to_s
Prawn::Document.generate(out, page_size: "A4", margin: 50, info: { Title: "Polices standard", Producer: "Arc Seuil essai" }) do |pdf|
  { "Helvetica" => "Consignes d'accueil", "Times-Roman" => "Règlement intérieur", "Courier" => "Code du badge" }.each do |family, title|
    pdf.font(family, style: :bold) { pdf.text title, size: 18 }
    pdf.move_down 4
    pdf.font(family) do
      pdf.text "Présentez-vous à l'accueil avec une pièce d'identité ; votre hôte vous accompagne jusqu'à la salle.", size: 12, leading: 2
    end
    pdf.font(family, style: :italic) { pdf.text "Merci de rendre le badge en partant.", size: 12 }
    pdf.move_down 14
  end
  # Symbol (« abgdp » = α β γ δ π) et ZapfDingbats (« 4 3 l n » = ✔ ✓ ● ■), lettres ASCII de leur encodage propre.
  pdf.font("Helvetica", style: :bold) { pdf.text "Symboles", size: 18 }
  pdf.move_down 10
  pdf.font("Symbol") { pdf.text "abgdp", size: 16 }
  pdf.font("ZapfDingbats") { pdf.text "4 3 l n", size: 16 }
end
raise "police incorporée inattendue" if File.binread(out).include?("/FontFile")

puts out
