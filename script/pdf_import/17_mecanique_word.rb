# Banc de l'import PDF (V2 point 16) : PDF de SYNTHÈSE qui reproduisent la mécanique des PDF Word réels (4 menus
# publiés, non versionnés) et des PDF hors jeu de la revue (Axionyx d.pdf, relecture2 bandeaux.pdf). Prawn place
# chaque mot lui-même : aucune dépendance au moteur d'un navigateur.
#   docker compose run --rm -u $(id -u):$(id -g) -e HOME=/tmp web bundle exec ruby script/pdf_import/17_mecanique_word.rb
require "prawn"
DIR = File.expand_path("../../spec/fixtures/pdf_import", __dir__)

# 17 : blancs posés par la POSITION, sans caractère espace (Word) ; texte justifié mot à mot ; mots collés légitimes.
Prawn::Document.generate("#{DIR}/17_word_espaces.pdf", page_size: "A4", margin: 60) do |pdf|
  pdf.font "Helvetica"
  y = pdf.cursor
  # « (HU) » en corps 10 puis « chou rouge » en corps 14, 2,1 pt plus loin : la mécanique exacte de word_4.
  pdf.draw_text "Saucisse de chevreuil", at: [ 0, y ], size: 14
  x = pdf.width_of("Saucisse de chevreuil ", size: 14)
  pdf.draw_text "(HU)", at: [ x, y ], size: 10
  x += pdf.width_of("(HU)", size: 10) + 2.1
  pdf.draw_text "chou rouge et frites", at: [ x, y ], size: 14
  y -= 40
  pdf.draw_text "Jarret d'agneau", at: [ 0, y ], size: 14
  x = pdf.width_of("Jarret d'agneau ", size: 14)
  pdf.draw_text "(IRL),", at: [ x, y ], size: 10
  x += pdf.width_of("(IRL),", size: 10) + 2.1
  pdf.draw_text "purée et légumes", at: [ x, y ], size: 14
  y -= 40
  # Mots collés légitimes, en un seul morceau : aucun blanc ajouté.
  pdf.draw_text "Menu à 12,50 l'assiette, servi à l'arbre de la cour.", at: [ 0, y ], size: 14
  y -= 40
  # Justifié mot à mot (Word) : chaque mot posé seul, les blancs élargis pour remplir la ligne, aucun caractère espace.
  words = ("Le visiteur porte son badge de manière visible pendant toute la durée de sa présence sur le site et le " \
           "rend à la réception au moment de son départ. Il reste accompagné de son hôte dans les zones protégées.").split
  width = pdf.bounds.width
  size = 14
  line = []
  lines = []
  words.each do |w|
    if pdf.width_of((line + [ w ]).join(" "), size: size) > width
      lines << line
      line = []
    end
    line << w
  end
  lines << line
  lines.each_with_index do |ws, i|
    last = i == lines.size - 1
    gap = last ? pdf.width_of(" ", size: size) : (width - ws.sum { |w| pdf.width_of(w, size: size) }) / (ws.size - 1)
    x = 0
    ws.each do |w|
      pdf.draw_text w, at: [ x, y ], size: size
      x += pdf.width_of(w, size: size) + gap
    end
    y -= 19
  end
end

# 18 : centrage (cs-M2 de la revue) : trois lignes centrées dont celle du milieu pleine largeur ; mentions centrées de
# bas de page sur un cadre à marges INÉGALES (word_1, word_3).
Prawn::Document.generate("#{DIR}/18_centre_pleine_largeur.pdf", page_size: "A4", margin: [ 60, 50, 60, 70 ]) do |pdf|
  pdf.font "Helvetica"
  pdf.font_size 11
  w = pdf.bounds.width
  pdf.text "Plat du jour", align: :center
  pdf.move_down 6
  mid = "Saucisse de chevreuil, sauce aux champignons des bois, polenta crémeuse maison et légumes du marché"
  # Corps choisi pour que la ligne fasse TOUTE la largeur du cadre (à 1 pt près), sur une seule ligne.
  s = 14.0
  s -= 0.05 while pdf.width_of(mid, size: s) > w - 0.5
  pdf.font_size(s) { pdf.text mid, align: :center }
  pdf.move_down 6
  pdf.text "Prix : douze francs", align: :center
  pdf.move_down 30
  pdf.text "Le restaurant est ouvert du lundi au vendredi, de 11 h 30 à 14 h, et le samedi midi sur réservation " \
           "pour les groupes de plus de huit personnes."
  pdf.move_down 30
  pdf.text "https://exemple.ch/ nos menus sont également disponibles sur notre site.", align: :center, size: 9
  pdf.move_down 8
  pdf.text "Pour plus d'informations sur les allergènes et la provenance des produits de nos plats du jour, veuillez " \
           "vous adresser à notre personnel de salle.", align: :center, size: 9
end

# 19 : filigrane pivoté et géant pâle ; blanc sur blanc ; blanc sur fond foncé (lisible) ; tableau en aplats colorés.
Prawn::Document.generate("#{DIR}/19_filigrane_fonds.pdf", page_size: "A4", margin: 50) do |pdf|
  pdf.font "Helvetica"
  pdf.font_size 11
  pdf.fill_color "dddddd"
  pdf.rotate(40, origin: [ 250, 380 ]) { pdf.draw_text "BROUILLON", at: [ 80, 380 ], size: 90 }
  pdf.draw_text "CONFIDENTIEL", at: [ 40, 120 ], size: 60
  pdf.fill_color "000000"
  pdf.text "Consignes d'accueil", size: 18, style: :bold
  pdf.move_down 10
  pdf.text "Le visiteur se présente à la réception et attend son hôte au salon."
  pdf.move_down 10
  pdf.fill_color "ffffff"
  pdf.text "TEXTE-BLANC-SUR-BLANC"
  pdf.fill_color "14326e"
  pdf.fill_rectangle [ 0, pdf.cursor - 6 ], pdf.bounds.width, 24
  pdf.fill_color "ffffff"
  pdf.draw_text "Bandeau blanc sur bleu foncé : lisible", at: [ 8, pdf.cursor - 22 ]
  pdf.move_down 50
  top = pdf.cursor
  [ [ "0f766e", "Zone", "Équipement" ], [ "ffffff", "Atelier", "Lunettes" ], [ "334155", "Quai", "Gilet jaune" ] ].each_with_index do |(bg, a, b), i|
    y = top - i * 22
    unless bg == "ffffff"
      pdf.fill_color bg
      pdf.fill_rectangle [ 0, y ], 200, 22
      pdf.fill_rectangle [ 200, y ], 250, 22
    end
    pdf.fill_color(bg == "ffffff" ? "000000" : "ffffff")
    pdf.draw_text a, at: [ 6, y - 15 ]
    pdf.draw_text b, at: [ 206, y - 15 ]
  end
  pdf.fill_color "000000"
  pdf.move_cursor_to top - 90
  pdf.text "Dernière ligne en noir."
end

# 27 : césures en fin de ligne (cs4-M1 de la revue, règle d'Axionyx 07h23) : tiret ordinaire (indiscernable d'un mot
# composé), trait d'union conditionnel U+00AD (césure certaine), suite en majuscule (mot composé, tiret gardé).
Prawn::Document.generate("#{DIR}/27_cesures.pdf", page_size: "A4", margin: 60) do |pdf|
  # Police TrueType embarquée : sa table ToUnicode garde U+00AD (en Helvetica de base, l'octet 0xAD est lu « - »).
  pdf.font "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
  pdf.font_size 12
  y = pdf.cursor
  [ "Le visiteur prend rendez-", "vous à l'accueil de Saint-", "Gall, puis la recon\u00AD", "struction est prévue." ].each do |line|
    pdf.draw_text line, at: [ 0, y ]
    y -= 15
  end
end
