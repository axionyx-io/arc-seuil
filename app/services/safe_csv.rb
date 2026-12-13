# frozen_string_literal: true

require "csv"

# CSV d'export (REC-03, URG-05) : UTF-8 avec BOM (ouverture correcte dans Excel), point-virgule (réglages
# régionaux suisses et français), et neutralisation des cellules qui commenceraient une formule (=, +, -, @,
# tabulation, retour chariot) par une apostrophe : un nom saisi au kiosque ne s'exécute jamais dans un tableur.
module SafeCsv
  BOM = "﻿"
  FORMULA = /\A[=+\-@\t\r]/

  module_function

  def generate(headers, rows)
    BOM + CSV.generate(col_sep: ";", force_quotes: false) do |csv|
      csv << headers.map { |h| neutralize(h) }
      rows.each { |row| csv << row.map { |cell| neutralize(cell) } }
    end
  end

  def neutralize(value)
    text = value.to_s
    text.match?(FORMULA) ? "'#{text}" : text
  end
end
