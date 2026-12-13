# frozen_string_literal: true

require "prawn"
require "prawn/table"

# Registre papier de secours (DISP-04) : feuille A4 paysage VIERGE, à imprimer d'avance et à remplir à la main quand
# Arc Seuil est indisponible. Aucune donnée de visiteur : en-tête (site, entité, date à compléter), consignes, colonnes
# du registre (arrivée, personne, entreprise, hôte, badge, règlement signé, départ), lignes d'écriture, et rappel de la
# durée de conservation de l'entité. Généré par le serveur seul, dans la langue choisie (FR/DE/EN). Polices PdfFonts
# (DejaVu embarquée, idéogrammes de secours ; lot du 11/12, item 1 : en Helvetica Windows-1252, un nom d'entité ou de site
# grec, cyrillique, arabe ou chinois s'imprimait « ? ») : un caractère introuvable est signalé en tête, jamais en silence ;
# un nom arabe ou hébreu s'imprime lié et de droite à gauche (BidiText).
class PaperRegisterPdf
  ROW_HEIGHT = 27
  WIDTHS = [ 0.08, 0.2, 0.15, 0.15, 0.08, 0.24, 0.1 ].freeze

  def initialize(site:, tenant:, retention_days:)
    @site = site
    @tenant = tenant
    @retention_days = retention_days
  end

  def render
    pdf = Prawn::Document.new(page_size: "A4", page_layout: :landscape, margin: 32,
                              info: { Title: I18n.t("paper_register.title"), Creator: "Arc Seuil" })
    @print = PdfFonts.apply!(pdf)
    pdf.font_size(9)
    header(pdf)
    table(pdf)
    pdf.move_down 6
    pdf.text @print.(I18n.t("paper_register.footer", days: @retention_days)), size: 8, color: "444444"
    pdf.render
  end

  private

  def header(pdf)
    # Le signalement dépend de TOUT le texte du document : on le calcule avant d'écrire (même ordre que RosterPdf).
    title = @print.(I18n.t("paper_register.title"))
    names = @print.line("#{@tenant.name} — #{@site.name}")
    date_line = @print.(I18n.t("paper_register.date_line"))
    instructions = I18n.t("paper_register.instructions").map { |line| @print.("• #{line}") }
    @headers = I18n.t("paper_register.headers").map { |h| @print.(h) }
    pdf.text title, size: 17, style: :bold
    pdf.text I18n.t("paper_register.missing_glyphs"), size: 9, style: :bold, color: "8B1A1A" if @print.missing?
    # Paragraphe de droite à gauche (nom d'entité arabe ou hébreu) : Prawn coupe les lignes puis retourne chacune
    # (direction :rtl), il reçoit donc l'ordre visuel à rebours, aligné à droite ; un nom long garde l'ordre de ses mots
    # d'une ligne à l'autre (suivi d'Axionyx 07h04, comme RosterPdf).
    if names.rtl?
      pdf.text names.text.reverse, size: 11, direction: :rtl, align: :right
    else
      pdf.text names.text, size: 11
    end
    pdf.move_down 4
    pdf.text date_line, size: 11
    pdf.move_down 4
    instructions.each { |line| pdf.text line, size: 8.5, color: "333333" }
    pdf.move_down 6
  end

  def table(pdf)
    blank = ((pdf.cursor - 30) / ROW_HEIGHT).floor - 1
    data = [ @headers ] + Array.new(blank) { Array.new(WIDTHS.size, "") }
    widths = WIDTHS.map { |w| w * pdf.bounds.width }
    pdf.table(data, header: true, column_widths: widths, cell_style: { size: 8.5, padding: [ 4, 4 ], border_color: "888888" }) do
      row(0).font_style = :bold
      row(0).background_color = "EEEEEE"
      row(1..blank).height = ROW_HEIGHT
    end
  end
end
