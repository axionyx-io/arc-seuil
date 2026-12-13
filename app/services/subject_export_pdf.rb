# frozen_string_literal: true

require "prawn"

# Export PDF des données d'une personne (RGPD-04), à côté du JSON : le MÊME document (DataSubject#export), rendu
# lisible, sans aucune donnée de plus ni de moins ; les valeurs sont recopiées telles quelles (dates ISO 8601, clés
# des champs). Polices PdfFonts, comme les autres PDF (lot du 11/12, item 1 ; relevé d'Axionyx : DejaVu seule
# imprimait « ? » pour un nom chinois et l'arabe en lettres isolées de gauche à droite) : DejaVu embarquée et
# idéogrammes de secours ; arabe et hébreu liés et de droite à gauche (BidiText). Un caractère qu'aucune police ne
# contient est remplacé par « ? » et le PDF le signale en tête, en renvoyant au fichier JSON, qui fait foi.
class SubjectExportPdf
  SECTIONS = %i[visits check_ins signatures questionnaires corrections tasks].freeze

  def initialize(data)
    @data = data
  end

  def render
    pdf = Prawn::Document.new(page_size: "A4", margin: 40, info: { Title: I18n.t("subject_export_pdf.title"), Creator: "Arc Seuil" })
    @print = PdfFonts.apply!(pdf)
    pdf.font_size(10)
    # Le signalement en tête dépend de TOUTES les valeurs : elles passent une fois par les polices avant d'écrire.
    values(@data).each { |value| @print.line(value) }
    pdf.text I18n.t("subject_export_pdf.title"), size: 16, style: :bold
    pdf.text I18n.t("subject_export_pdf.missing_glyphs"), size: 9, style: :bold, color: "8b1a1a" if @print.missing?
    write(pdf, "#{I18n.t('subject_export_pdf.tenant')} : #{@data[:tenant]}")
    write(pdf, "#{I18n.t('subject_export_pdf.generated_at')} : #{@data[:generated_at]}")
    pdf.move_down 4
    pdf.text I18n.t("subject_export_pdf.json_reference"), size: 8, color: "444444"
    identity(pdf)
    SECTIONS.each { |section| list(pdf, section) }
    pdf.render
  end

  private

  def identity(pdf)
    heading(pdf, I18n.t("subject_export_pdf.identity"))
    fields(pdf, @data[:identity])
  end

  def list(pdf, section)
    rows = Array(@data[section])
    heading(pdf, "#{I18n.t("subject_export_pdf.#{section}")} (#{rows.size})")
    rows.each_with_index do |row, index|
      pdf.move_down 4 if index.positive?
      fields(pdf, row)
    end
  end

  # Une ligne « libellé : valeur » par champ ; une valeur structurée (réponses du formulaire) donne « libellé · sous-clé :
  # valeur ». Libellés et valeurs codées (statut, canal, règlement, oui/non) traduits (audit neutre du 26/11 : clés
  # anglaises) ; une sous-clé propre à l'entité (champ personnalisé) reste telle quelle.
  def fields(pdf, row)
    row.to_h.each do |key, value|
      case value
      when Hash then value.each { |sub, sub_value| line(pdf, "#{label(key)} · #{label(sub)}", sub_value) }
      # Liste de lignes (documents déposés, VIS-13) : « libellé · sous-libellé : valeur » pour chacune.
      when Array then value.each { |item| item.is_a?(Hash) ? item.each { |sub, v| line(pdf, "#{label(key)} · #{label(sub)}", v) } : line(pdf, label(key), item) }
      else line(pdf, label(key), display(key, value))
      end
    end
  end

  def label(key) = I18n.t("subject_export_pdf.fields.#{key}", default: key.to_s)

  VALUE_GROUPS = { "status" => "status", "origin" => "origin", "via" => "via", "policy" => "policy" }.freeze

  def display(key, value)
    return I18n.t("subject_export_pdf.values.boolean.#{value}") if [ true, false ].include?(value)

    group = VALUE_GROUPS[key.to_s]
    group && value.present? ? I18n.t("subject_export_pdf.values.#{group}.#{value}", default: value.to_s) : value
  end

  def heading(pdf, text)
    pdf.move_down 10
    write(pdf, text, size: 12, style: :bold)
  end

  def line(pdf, key, value)
    value = I18n.t("subject_export_pdf.values.boolean.#{value}") if [ true, false ].include?(value)
    write(pdf, "#{key} : #{value}")
  end

  # Une ligne du document, par les polices : « ? » pour un caractère introuvable, formes liées et ordre visuel. Un
  # paragraphe de droite à gauche (valeur seule, ou libellé traduit en arabe ou en hébreu) : Prawn coupe les lignes puis
  # retourne chacune (direction :rtl), il reçoit donc l'ordre visuel à rebours, aligné à droite (comme RosterPdf).
  def write(pdf, text, **options)
    text.to_s.split("\n", -1).each do |row|
      visual = @print.line(row)
      if visual.rtl?
        pdf.text visual.text.reverse, direction: :rtl, align: :right, **options
      else
        pdf.text visual.text, **options
      end
    end
  end

  # Toutes les valeurs du document et les clés propres à l'entité (sous-clés des réponses), aplaties : pour savoir avant
  # d'écrire si un caractère manque aux polices.
  def values(node)
    case node
    when Hash then node.flat_map { |k, v| [ k.to_s, *values(v) ] }
    when Array then node.flat_map { |v| values(v) }
    else [ node.to_s ]
    end
  end
end
