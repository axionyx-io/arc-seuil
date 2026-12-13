require "prawn"; require "prawn/table"
Prawn::Document.generate("/h/b.pdf", page_size: "A4", margin: 50) do |pdf|
  pdf.font_size 11
  pdf.font("Helvetica", style: :bold) { pdf.text "Plaquette d'accueil — Équipe Sécurité", size: 20 }
  pdf.move_down 8
  pdf.text "Merci de lire ces trois paragraphes avant votre première visite sur le site.", leading: 3
  pdf.move_down 6
  pdf.font("Helvetica", style: :bold) { pdf.text "Horaires et accès", size: 14 }
  pdf.column_box([ 0, pdf.cursor ], columns: 2, width: pdf.bounds.width, height: 150, spacer: 20) do
    pdf.text "L'accueil est ouvert du lundi au vendredi de huit heures à dix-sept heures. Les visiteurs sont attendus par leur hôte à l'entrée principale, où le badge leur est remis contre signature.", leading: 2
    pdf.move_down 6
    pdf.text "Le parking visiteurs se trouve derrière le bâtiment B ; les places sont limitées et attribuées dans l'ordre d'arrivée, sans réservation possible.", leading: 2
    pdf.move_down 6
    pdf.text "La cafétéria est accessible aux visiteurs accompagnés uniquement, entre onze heures trente et quatorze heures.", leading: 2
  end
  pdf.move_down 12
  pdf.table([ [ "Étage", "Service" ], [ "Rez", "Réception" ], [ "Premier", "Comptabilité" ] ], header: true, cell_style: { size: 10 })
  pdf.move_down 10
  pdf.font("Helvetica", style: :italic) { pdf.text "Dernière mise à jour : décembre 2026." }
end
File.write("/h/b_truth.txt", [
 "Plaquette d'accueil — Équipe Sécurité",
 "Merci de lire ces trois paragraphes avant votre première visite sur le site.",
 "Horaires et accès",
 "L'accueil est ouvert du lundi au vendredi de huit heures à dix-sept heures. Les visiteurs sont attendus par leur hôte à l'entrée principale, où le badge leur est remis contre signature.",
 "Le parking visiteurs se trouve derrière le bâtiment B ; les places sont limitées et attribuées dans l'ordre d'arrivée, sans réservation possible.",
 "La cafétéria est accessible aux visiteurs accompagnés uniquement, entre onze heures trente et quatorze heures.",
 "Étage Service Rez Réception Premier Comptabilité",
 "Dernière mise à jour : décembre 2026." ].join("\n"))
