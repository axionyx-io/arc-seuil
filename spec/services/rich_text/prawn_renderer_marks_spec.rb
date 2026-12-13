# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : V2-15 (E5 rendu identique page / PDF). Geste final du 08/12 04h33 (Axionyx, point 15) :
# l'italique disparaissait dans le PDF du règlement (vendor/fonts sans oblique, l'italique reprenait le droit). Contrôle
# par pdf-reader sur ce que le PDF DESSINE : police réellement employée par chaque marque (Oblique, Bold, BoldOblique),
# couleur de remplissage, trait du soulignement, marqueurs de listes ; aussi dans une cellule de tableau.

# Ce que le PDF dessine : polices choisies (Tf, nom de base sans préfixe de sous-ensemble), couleurs de remplissage
# (rg, scn), traits (l), texte.
module PrawnRendererMarks
  class DrawnPdf
    attr_reader :fonts, :colors, :lines

    def initialize(body)
      @fonts = []
      @colors = []
      @lines = 0
      reader = PDF::Reader.new(StringIO.new(body))
      @text = reader.pages.map(&:text).join("\n")
      reader.pages.each do |page|
        @page_fonts = page.fonts
        page.walk(self)
      end
    end

    def text = @text.squeeze(" ")
    def set_text_font_and_size(label, _size) = @fonts << @page_fonts.fetch(label)[:BaseFont].to_s.sub(/\A\h{6}\+|\A[A-Z]{6}\+/, "")
    def set_rgb_color_for_nonstroking(red, green, blue) = @colors << [ red, green, blue ].map { |c| (c * 255).round }
    # Prawn pose la couleur dans l'espace DeviceRGB (cs) puis par scn (ou sc), pas par rg.
    def set_color_for_nonstroking_and_special(*args) = rgb(args)
    def set_color_for_nonstroking(*args) = rgb(args)
    def rgb(args) = (@colors << args.first(3).map { |c| (c * 255).round } if args.size >= 3 && args.first(3).all?(Numeric))
    def append_line(*) = @lines += 1
  end
end

RSpec.describe RichText::PrawnRenderer do
  def doc(*content) = RichText::Document.parse({ "type" => "doc", "content" => content }, profile: :long)
  def para(text, *marks) = { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text, "marks" => marks.presence }.compact ] }
  def drawn(*content) = PrawnRendererMarks::DrawnPdf.new(described_class.render(doc(*content)))

  it "italique, gras et gras italique : chacun dans sa police (Oblique, Bold, BoldOblique)" do
    pdf = drawn(para("droit"), para("penché", { "type" => "italic" }), para("appuyé", { "type" => "bold" }),
                para("les deux", { "type" => "bold" }, { "type" => "italic" }))
    expect(pdf.fonts.uniq).to include("DejaVuSans", "DejaVuSans-Oblique", "DejaVuSans-Bold", "DejaVuSans-BoldOblique")
    expect(pdf.text).to include("droit", "penché", "appuyé", "les deux")
  end

  # L'oblique de DejaVu n'a pas l'arabe (l'écriture arabe n'a pas d'italique) : un mot arabe en italique reste lisible, en
  # droit, au lieu d'un glyphe vide ; le latin du même paragraphe reste penché.
  it "italique sur de l'arabe : dessiné en droit (police de secours), jamais en glyphe vide ; le latin voisin penché" do
    pdf = drawn({ "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Nom : ", "marks" => [ { "type" => "italic" } ] },
                                                         { "type" => "text", "text" => "العربية", "marks" => [ { "type" => "italic" } ] } ] })
    expect(pdf.text).to match(/[\u0600-\u06FF\uFB50-\uFDFF\uFE70-\uFEFF]{3}/)
    expect(pdf.fonts).to include("DejaVuSans-Oblique", "DejaVuSans")
  end

  # Geste du 08/12 (point 16, Axionyx 04h10) : un titre restait seul en bas de page, son texte sur la page suivante. Le
  # titre est gardé avec le début du paragraphe qui le suit, à toute position de la page (de 1 à 70 paragraphes avant).
  it "un titre n'est jamais le dernier élément d'une page : il reste avec le début de son paragraphe" do
    filler = "Ligne de remplissage du règlement, assez longue pour occuper la largeur de la page du PDF. " * 2
    separated = (1..70).filter_map do |n|
      body = Array.new(n) { para(filler) } +
             [ { "type" => "heading", "attrs" => { "level" => 2 }, "content" => [ { "type" => "text", "text" => "TITREGARDE" } ] },
               para("SUITEDUTITRE #{filler}") ]
      pages = PDF::Reader.new(StringIO.new(described_class.render(doc(*body)))).pages.map(&:text)
      title = pages.index { |t| t.include?("TITREGARDE") }
      text = pages.index { |t| t.include?("SUITEDUTITRE") }
      n if title != text
    end
    expect(separated).to eq([])
  end

  # Revue te-m1 : titre suivi d'un sous-titre puis du texte ; les trois restent ensemble.
  it "titre, sous-titre et début du texte restent sur la même page, à toute position" do
    filler = "Ligne de remplissage du règlement, assez longue pour occuper la largeur de la page du PDF. " * 2
    heading = ->(level, text) { { "type" => "heading", "attrs" => { "level" => level }, "content" => [ { "type" => "text", "text" => text } ] } }
    separated = (1..70).filter_map do |n|
      body = Array.new(n) { para(filler) } + [ heading.call(1, "GRANDTITRE"), heading.call(2, "SOUSTITRE"), para("SUITEDUTITRE #{filler}") ]
      pages = PDF::Reader.new(StringIO.new(described_class.render(doc(*body)))).pages.map(&:text)
      n if %w[GRANDTITRE SOUSTITRE SUITEDUTITRE].map { |word| pages.index { |t| t.include?(word) } }.uniq.size > 1
    end
    expect(separated).to eq([])
  end

  # Revue te-m2 (Axionyx 05h37, décision Axionyx 04h16) : une suite de titres plus haute qu'une page ne crée jamais une
  # cascade de pages presque vides (une par titre) ; la réserve est bornée à la hauteur utile d'une page.
  it "30 titres consécutifs puis du texte : pages pleines, jamais une page par titre" do
    headings = (1..30).map { |i| { "type" => "heading", "attrs" => { "level" => 2 }, "content" => [ { "type" => "text", "text" => "TITRE#{i}" } ] } }
    pages = PDF::Reader.new(StringIO.new(described_class.render(doc(*headings, para("TEXTEFINAL"))))).pages.map(&:text)
    expect(pages.size).to be <= 2
    expect(pages.join(" ")).to include("TITRE1", "TITRE30", "TEXTEFINAL")
  end

  it "un texte sans italique n'emploie aucune police oblique" do
    expect(drawn(para("droit"), para("appuyé", { "type" => "bold" })).fonts.grep(/Oblique/)).to be_empty
  end

  it "italique dans une cellule de tableau (balise <i>) : police oblique" do
    cell = ->(text, marks) { { "type" => "tableCell", "content" => [ para(text, *marks) ] } }
    table = { "type" => "table", "content" => [ { "type" => "tableRow", "content" => [ cell.call("case penchée", [ { "type" => "italic" } ]),
                                                                                        cell.call("case droite", []) ] } ] }
    pdf = drawn(table)
    expect(pdf.fonts).to include("DejaVuSans-Oblique")
    expect(pdf.text).to include("case penchée", "case droite")
  end

  it "souligné : un trait dessiné ; sans soulignement : aucun" do
    expect(drawn(para("souligné", { "type" => "underline" })).lines).to be >= 1
    expect(drawn(para("simple")).lines).to eq(0)
  end

  it "couleur du texte : remplissage à la couleur du schéma (red-700 = #B91C1C)" do
    pdf = drawn(para("rouge", { "type" => "textStyle", "attrs" => { "color" => "red-700" } }))
    expect(pdf.colors).to include([ 0xB9, 0x1C, 0x1C ])
  end

  it "listes à puces et numérotées : marqueurs et éléments, italique compris dans un élément" do
    item = ->(text, *marks) { { "type" => "listItem", "content" => [ para(text, *marks) ] } }
    pdf = drawn({ "type" => "bulletList", "content" => [ item.call("premier point"), item.call("point penché", { "type" => "italic" }) ] },
                { "type" => "orderedList", "content" => [ item.call("étape un"), item.call("étape deux") ] })
    expect(pdf.text).to include("•", "premier point", "point penché", "1.", "étape un", "2.", "étape deux")
    expect(pdf.fonts).to include("DejaVuSans-Oblique")
  end
end
