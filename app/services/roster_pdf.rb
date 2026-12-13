# frozen_string_literal: true

require "prawn"
require "prawn/table"

# Liste de personnes sur site en PDF A4 (REC-03 présents ; URG-05 liste d'urgence) : titre, site, horodatage dans
# le fuseau du site, bandeau facultatif (« EXERCICE »), tableau répété en tête de chaque page, pagination. Généré
# par le serveur seul, sans adaptateur externe (DISP-02). Polices PdfFonts (DejaVu embarquée, idéogrammes de secours) :
# tout nom s'imprime tel quel ; un caractère introuvable est signalé en tête (jamais « ???? » en silence). Un nom arabe ou
# hébreu s'imprime lié et de droite à gauche (BidiText), aligné à droite dans sa cellule, même sur plusieurs lignes.
class RosterPdf
  # count : personnes annoncées en tête quand une ligne en représente plusieurs (groupe, audit neutre du 26/11).
  def initialize(title:, site:, generated_at:, headers:, rows:, banner: nil, footer: nil, count: nil)
    @count = count
    @title = title
    @site = site
    @generated_at = generated_at.in_time_zone(site.zone)
    @headers = headers
    @rows = rows
    @banner = banner
    @footer = footer
  end

  def render
    pdf = Prawn::Document.new(page_size: "A4", page_layout: :landscape, margin: 36, info: { Title: @title.to_s, Creator: "Arc Seuil" })
    @print = PdfFonts.apply!(pdf)
    pdf.font_size(10)
    cells = ([ @headers ] + @rows).map { |row| row.map { |cell| cell(pdf, cell) } }
    banner(pdf) if @banner
    pdf.text @print.(@title), size: 18, style: :bold
    pdf.text I18n.t("exports.missing_glyphs"), size: 9, style: :bold, color: "8B1A1A" if @print.missing?
    pdf.text @print.("#{@site.name} — #{I18n.l(@generated_at, format: :long)} (#{@site.time_zone})"), color: "444444"
    pdf.text @print.(I18n.t("exports.count", count: @count || @rows.size)), color: "444444"
    pdf.move_down 10
    table(pdf, cells)
    pdf.move_down 8
    pdf.text @print.(@footer), size: 8, color: "666666" if @footer
    pdf.number_pages @print.(I18n.t("exports.page")), at: [ pdf.bounds.right - 120, -6 ], width: 120, align: :right, size: 8
    pdf.render
  end

  private

  # Cellule de droite à gauche : Prawn coupe les lignes puis retourne chacune (direction :rtl) ; il reçoit donc l'ordre
  # visuel à rebours, et chaque ligne coupée revient à l'ordre visuel, la première à droite.
  def cell(pdf, text)
    line = @print.line(text)
    line.rtl? ? RtlCell.new(pdf, [ 0, 0 ], content: line.text.reverse) : line.text
  end

  # Cellule de tableau dessinée de droite à gauche (alignée à droite) ; seule la direction change.
  class RtlCell < Prawn::Table::Cell::Text
    def draw_content
      direction = @pdf.text_direction
      @pdf.text_direction = :rtl
      super
    ensure
      @pdf.text_direction = direction
    end
  end

  def banner(pdf)
    pdf.fill_color "B00020"
    pdf.fill_rectangle [ pdf.bounds.left, pdf.cursor ], pdf.bounds.width, 26
    pdf.fill_color "FFFFFF"
    pdf.text_box @print.(@banner), at: [ pdf.bounds.left, pdf.cursor - 6 ], width: pdf.bounds.width, align: :center, style: :bold, size: 14
    pdf.fill_color "000000"
    pdf.move_down 34
  end

  def table(pdf, data)
    if @rows.empty?
      pdf.text @print.(I18n.t("exports.empty")), style: :italic
      return
    end
    pdf.table(data, header: true, width: pdf.bounds.width, cell_style: { size: 9, padding: [ 4, 5 ], border_color: "BBBBBB" }) do
      row(0).font_style = :bold
      row(0).background_color = "EEEEEE"
    end
  end
end
