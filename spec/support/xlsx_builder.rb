# frozen_string_literal: true

require "zip"

# Classeur XLSX minimal (une feuille, cellules en texte) pour les specs d'import : écrit à la main, sans gemme d'écriture.
module XlsxBuilder
  def build_xlsx(rows)
    buffer = Zip::OutputStream.write_buffer do |zip|
      { "[Content_Types].xml" => %(<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="xml" ContentType="application/xml"/><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>),
        "_rels/.rels" => %(<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>),
        "xl/workbook.xml" => %(<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Feuille1" sheetId="1" r:id="rId1"/></sheets></workbook>),
        "xl/_rels/workbook.xml.rels" => %(<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>),
        "xl/worksheets/sheet1.xml" => xlsx_sheet(rows) }.each do |name, body|
        zip.put_next_entry(name)
        zip.write(body)
      end
    end
    buffer.string
  end

  def xlsx_sheet(rows)
    cells = rows.each_with_index.map do |row, r|
      "<row r=\"#{r + 1}\">" + row.each_with_index.map { |v, c| "<c r=\"#{('A'.ord + c).chr}#{r + 1}\" t=\"inlineStr\"><is><t>#{v}</t></is></c>" }.join + "</row>"
    end
    %(<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>#{cells.join}</sheetData></worksheet>)
  end
end

RSpec.configure { |config| config.include XlsxBuilder }
