# frozen_string_literal: true

require "csv"
require "zip"
require "tempfile"

# Import d'une liste de visiteurs pour une visite de groupe (VIS-07), CSV ou Excel (.xlsx), sans rien enregistrer :
# le résultat préremplit le formulaire de visite. Garde-fous (plan du lot 1 §4.5) : 2 Mo et 500 lignes au plus
# (au-delà, fichier refusé en entier) ; XLSX contrôlé AVANT ouverture (bombe de décompression, macros, liens
# externes) ; encodage UTF-8 exigé pour un CSV ; cellules commençant par = + - @ tabulation ou retour chariot
# refusées (injection de formules) ; le rapport d'erreurs ne cite que des numéros de ligne et des champs, jamais
# les valeurs ; aucune valeur importée n'est journalisée.
class VisitorImport
  MAX_BYTES = 2.megabytes
  MAX_ROWS = 500
  MAX_UNCOMPRESSED = 20.megabytes
  MAX_RATIO = 100
  MAX_SHEET_BYTES = 5.megabytes
  FIELDS = %w[salutation first_name last_name company job_title email phone].freeze
  # Civilité (V2-4) : Madame/Monsieur dans les trois langues, ou la valeur technique ; vide permis, jamais devinée.
  SALUTATION_WORDS = { "madame" => "ms", "frau" => "ms", "ms" => "ms", "mrs" => "ms", "monsieur" => "mr", "herr" => "mr", "mr" => "mr" }.freeze
  FORMULA = /\A[=+\-@\t\r]/
  # Un numéro de téléphone international commence légitimement par « + » : il n'est pas une formule.
  PHONE = %r{\A\+[\d .()/-]{4,30}\z}

  # Libellés des en-têtes (modèle téléchargeable, en-têtes reconnus) ; une sous-classe (SiteStaffImport) a les siens.
  HEADERS_SCOPE = "app.visits.import.headers"

  Result = Data.define(:rows, :errors, :fatal)

  def self.template_csv(locale = I18n.locale)
    CSV.generate(col_sep: ";") { |csv| csv << self::FIELDS.map { |f| I18n.t("#{self::HEADERS_SCOPE}.#{f}", locale: locale) } }
  end

  # En-têtes reconnus dans les trois langues (ceux du modèle téléchargeable) et les clés techniques.
  def self.headers
    @headers ||= self::FIELDS.index_with do |field|
      I18n.available_locales.map { |l| I18n.t("#{self::HEADERS_SCOPE}.#{field}", locale: l).downcase } + [ field ]
    end
  end

  def initialize(file)
    @file = file
  end

  def call
    return fatal(:blank) if @file.blank? || !@file.respond_to?(:read)
    return fatal(:too_large) if @file.size.to_i > MAX_BYTES

    bytes = @file.read.to_s.b
    return fatal(:blank) if bytes.empty?

    table = bytes.start_with?("PK\x03\x04".b) ? read_xlsx(bytes) : read_csv(bytes)
    return table if table.is_a?(Result)

    validate(table)
  end

  private

  def fatal(reason) = Result.new(rows: [], errors: [], fatal: I18n.t("app.visits.import.errors.#{reason}", max: MAX_ROWS))

  def read_csv(bytes)
    text = bytes.dup.force_encoding(Encoding::UTF_8)
    return fatal(:encoding) unless text.valid_encoding?

    text = text.delete_prefix("﻿")
    separator = text.lines.first.to_s.count(";") > text.lines.first.to_s.count(",") ? ";" : ","
    CSV.parse(text, col_sep: separator, liberal_parsing: true)
  rescue CSV::MalformedCSVError
    fatal(:unreadable)
  end

  # Contrôle de l'archive avant toute ouverture par roo : taille décompressée, taux de compression, macros, liens.
  def read_xlsx(bytes)
    Zip.validate_entry_sizes = true # une entrée qui ment sur sa taille lève une erreur à la lecture
    Zip::File.open_buffer(StringIO.new(bytes)) do |zip|
      entries = zip.entries
      return fatal(:macros) if entries.any? { |e| e.name.match?(%r{vbaProject\.bin|externalLink}i) }

      total = entries.sum(&:size)
      compressed = [ entries.sum(&:compressed_size), 1 ].max
      return fatal(:bomb) if total > MAX_UNCOMPRESSED || total / compressed > MAX_RATIO
      return fatal(:bomb) if entries.any? { |e| e.name.start_with?("xl/worksheets/") && e.size > MAX_SHEET_BYTES }
      # Aucune DTD ni entité dans les parties XML (relecture b18) : refus avant que roo n'analyse quoi que ce soit.
      return fatal(:unreadable) if entries.any? { |e| e.name.end_with?(".xml", ".rels") && e.get_input_stream.read.match?(/<!DOCTYPE|<!ENTITY/i) }
    end
    Tempfile.create([ "import", ".xlsx" ], binmode: true) do |tmp|
      tmp.write(bytes)
      tmp.flush
      workbook = Roo::Excelx.new(tmp.path, file_warning: :ignore)
      begin
        sheet = workbook.sheet(0)
        return [] if sheet.last_row.nil?
        return fatal(:too_many_rows) if sheet.last_row > MAX_ROWS + 1

        (sheet.first_row..sheet.last_row).map { |i| sheet.row(i).map { |cell| cell.to_s } }
      ensure
        workbook.close # roo extrait le XML (données en clair) dans un dossier temporaire : supprimé tout de suite
      end
    end
  rescue Zip::Error, ArgumentError, Roo::Error, Nokogiri::XML::SyntaxError, Zlib::Error, SystemCallError, KeyError,
         NoMethodError, SystemStackError
    fatal(:unreadable)
  end

  def validate(table)
    table = table.reject { |row| row.compact.all? { |cell| cell.to_s.strip.empty? } }
    return fatal(:blank) if table.empty?

    columns = header_map(table.first)
    return fatal(:headers) if columns.nil?
    return fatal(:too_many_rows) if table.size - 1 > MAX_ROWS

    rows = []
    errors = []
    table.drop(1).each_with_index do |row, index|
      line = index + 2
      data = columns.transform_values { |col| row[col].to_s.strip }
      data["salutation"] = salutation_value(data["salutation"]) if data.key?("salutation")
      problems = problems_for(data)
      if problems.any?
        errors << { line: line, fields: problems }
      else
        rows << data.compact_blank
      end
    end
    Result.new(rows: rows, errors: errors, fatal: nil)
  end

  def header_map(header)
    names = header.map { |h| h.to_s.strip.downcase }
    map = self.class::FIELDS.to_h { |field| [ field, names.index { |name| self.class.headers[field].include?(name) } ] }.compact
    map.key?("last_name") ? map : nil
  end

  # Civilité lue (Madame, Frau, Ms, Monsieur, Herr, Mr…) → ms / mr ; vide → vide ; autre → « ? » (ligne refusée).
  def salutation_value(value)
    return "" if value.blank?

    SALUTATION_WORDS.fetch(value.to_s.strip.downcase.delete_suffix("."), "?")
  end

  # Champs refusés d'une ligne, avec leur motif ; jamais la valeur elle-même.
  def problems_for(data)
    problems = {}
    problems["salutation"] = I18n.t("app.forms.invalid") if data["salutation"] == "?"
    data.each do |field, value|
      formula = value.match?(FORMULA) && !(field == "phone" && value.match?(PHONE))
      problems[field] = I18n.t("app.visits.import.errors.formula") if formula
      problems[field] ||= I18n.t("app.forms.too_long", count: 120) if value.length > 120
    end
    problems["last_name"] ||= I18n.t("app.forms.blank") if data["last_name"].blank?
    if data["email"].present? && !data["email"].match?(URI::MailTo::EMAIL_REGEXP)
      problems["email"] ||= I18n.t("app.forms.invalid")
    end
    problems
  end
end
