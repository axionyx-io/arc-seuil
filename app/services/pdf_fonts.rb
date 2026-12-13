# frozen_string_literal: true

# Polices des PDF du domaine urgence et des étiquettes (liste d'urgence, copie hors ligne, rapport post-évacuation,
# registre des présents, étiquette du visiteur ; revue review_rec10_audit, MEDIUM : en Helvetica Windows-1252, un nom
# grec, cyrillique, arabe, chinois ou vietnamien s'imprimait « ???? » sur la liste d'urgence).
# - DejaVu Sans, Bold, Oblique et Bold Oblique, embarquées (vendor/fonts, licence Bitstream Vera, celles de l'export RGPD) :
#   latin étendu (vietnamien compris), grec, cyrillique, hébreu, arabe, arménien, géorgien ;
# - idéogrammes (chinois, japonais, coréen) : police de secours de l'installation, SEUIL_PDF_CJK_FONT ou la première
#   trouvée parmi CJK_CANDIDATES (fonts-wqy-microhei, installée par le Dockerfile ; docs/installation.md) ;
# - un caractère qu'aucune police ne contient est imprimé « ? » ET le PDF le signale en tête (jamais en silence).
# - arabe et hébreu : lettres liées et ordre de droite à gauche par BidiText (ICU) ; une
#   forme liée absente de la police retombe sur les lettres isolées, jamais sur « ? » quand la lettre existe.
module PdfFonts
  DIR = Rails.root.join("vendor/fonts")
  # La première est installée dans l'étage BASE du Dockerfile (image de production comprise, G5 Axionyx du 14/11
  # 12h49 : liste d'urgence = sécurité des personnes) ; spec/services/pdf_fonts_spec.rb échoue si elle manque.
  CJK_CANDIDATES = %w[
    /usr/share/fonts/truetype/wqy/wqy-microhei.ttc
    /usr/share/fonts/truetype/wqy/wqy-zenhei.ttc
    /usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc
    /usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc
  ].freeze

  module_function

  def cjk_path
    [ ENV["SEUIL_PDF_CJK_FONT"].presence, *CJK_CANDIDATES ].compact.find { |path| File.file?(path) }
  end

  # Enregistre les polices sur le document et choisit DejaVu ; rend un objet qui sait si un texte est imprimable.
  def apply!(pdf)
    # Les quatre styles sont déclarés (régression de 71ebe31 : « DejaVu (italic) is not a known font » sur la liste
    # d'urgence VIDE, imprimée en italique), chacun dans SA police : l'italique d'un règlement se voit dans son PDF
    # (geste final du 08/12, point 15 : il reprenait le droit). Obliques du même build que les droites (Debian 2.37-6).
    pdf.font_families.update("DejaVu" => { normal: DIR.join("DejaVuSans.ttf").to_s, bold: DIR.join("DejaVuSans-Bold.ttf").to_s,
                                           italic: DIR.join("DejaVuSans-Oblique.ttf").to_s,
                                           bold_italic: DIR.join("DejaVuSans-BoldOblique.ttf").to_s })
    # Secours de l'italique : les obliques n'ont pas l'arabe (écriture sans italique) ; un caractère absent de l'oblique est
    # dessiné par la droite du même poids (glyphe lisible, jamais vide), avant le secours des idéogrammes.
    pdf.font_families.update("DejaVuDroite" => { normal: DIR.join("DejaVuSans.ttf").to_s, bold: DIR.join("DejaVuSans-Bold.ttf").to_s,
                                                 italic: DIR.join("DejaVuSans.ttf").to_s, bold_italic: DIR.join("DejaVuSans-Bold.ttf").to_s })
    fallbacks = [ "DejaVuDroite" ]
    fonts = [ pdf.find_font("DejaVu") ]
    if (cjk = cjk_path)
      face = cjk.end_with?(".ttc") ? { file: cjk, font: 0 } : cjk
      pdf.font_families.update("CJK" => { normal: face, bold: face, italic: face, bold_italic: face })
      fallbacks << "CJK"
      fonts << pdf.find_font("CJK")
    end
    pdf.fallback_fonts(fallbacks)
    pdf.font("DejaVu")
    Printable.new(fonts)
  end

  # Texte réduit à ce que les polices savent dessiner (« ? » sinon), en formes liées et en ordre visuel ; missing? dit si
  # un remplacement a eu lieu.
  class Printable
    def initialize(fonts)
      @fonts = fonts
      @missing = false
    end

    # Ligne par ligne, dans l'ordre où Prawn dessine (de gauche à droite).
    def call(text)
      text.to_s.split("\n", -1).map { |row| line(row).text }.join("\n")
    end

    # Une ligne : texte visuel et sens de son paragraphe (BidiText::Line). ICU absent ou en erreur : texte logique non mis
    # en forme (lettres isolées, lisibles une à une), jamais d'erreur (G5 Axionyx de de424dbe, MEDIUM : URG-05, DISP-02).
    def line(text)
      text = text.to_s
      shaped = BidiText.shape(text)
      shaped = text unless shaped.each_char.all? { |char| present?(char) }
      BidiText.visual(printable(shaped))
    rescue LoadError, StandardError => error
      Rails.logger.warn("PdfFonts : ordre de droite à gauche indisponible (#{error.class}, texte de #{text.length} caractères)")
      BidiText::Line.new(printable(text), false)
    end

    def missing? = @missing

    private

    def printable(text) = text.each_char.map { |char| present?(char) ? char : missing! }.join

    def present?(char) = char.match?(/\s/) || @fonts.any? { |font| font.glyph_present?(char) }

    def missing!
      @missing = true
      "?"
    end
  end
end
