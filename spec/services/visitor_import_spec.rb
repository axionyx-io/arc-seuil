# frozen_string_literal: true

require "rails_helper"
require "zip"

# VIS-07 et plan du lot 1 §4.5 : import borné, fichiers piégés refusés avant ouverture, formules neutralisées.
RSpec.describe VisitorImport do
  def upload(content, name = "liste.csv", type = "text/csv")
    Rack::Test::UploadedFile.new(StringIO.new(content.b), type, original_filename: name)
  end

  def csv(rows, sep: ";") = "Prénom#{sep}Nom#{sep}Entreprise#{sep}E-mail#{sep}Téléphone\n" + rows.map { |r| r.join(sep) }.join("\n")

  def xlsx(rows, extra: {})
    buffer = Zip::OutputStream.write_buffer do |zip|
      { "[Content_Types].xml" => %(<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="xml" ContentType="application/xml"/><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>),
        "_rels/.rels" => %(<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>),
        "xl/workbook.xml" => %(<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Feuille1" sheetId="1" r:id="rId1"/></sheets></workbook>),
        "xl/_rels/workbook.xml.rels" => %(<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>),
        "xl/worksheets/sheet1.xml" => sheet_xml(rows) }.merge(extra).each do |name, body|
        zip.put_next_entry(name)
        zip.write(body)
      end
    end
    buffer.string
  end

  def sheet_xml(rows)
    cells = rows.each_with_index.map do |row, r|
      "<row r=\"#{r + 1}\">" + row.each_with_index.map { |v, c| "<c r=\"#{('A'.ord + c).chr}#{r + 1}\" t=\"inlineStr\"><is><t>#{v}</t></is></c>" }.join + "</row>"
    end
    %(<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>#{cells.join}</sheetData></worksheet>)
  end

  it "importe 47 lignes valables sur 50 et liste les 3 refusées par numéro de ligne, sans leurs valeurs" do
    rows = Array.new(50) { |i| [ "Prénom#{i}", "Nom#{i}", "Radium SA", "v#{i}@x.example", "+41 21 000 00 #{i.to_s.rjust(2, '0')}" ] }
    rows[4][1] = ""                      # nom manquant
    rows[9][3] = "pas-un-mail"            # e-mail
    rows[19][2] = "=HYPERLINK(\"x\")"     # formule
    result = described_class.new(upload(csv(rows))).call
    expect([ result.fatal, result.rows.size, result.errors.map { |e| e[:line] } ]).to eq([ nil, 47, [ 6, 11, 21 ] ])
    expect(result.errors.to_json).not_to include("HYPERLINK", "pas-un-mail")
    expect(result.rows.first).to eq("first_name" => "Prénom0", "last_name" => "Nom0", "company" => "Radium SA",
                                    "email" => "v0@x.example", "phone" => "+41 21 000 00 00")
  end

  it "lit un CSV séparé par des virgules, avec BOM et en-têtes anglais, et un XLSX conforme" do
    english = "﻿First name,Last name\nMarie,Curie\n"
    expect(described_class.new(upload(english)).call.rows).to eq([ { "first_name" => "Marie", "last_name" => "Curie" } ])
    result = described_class.new(upload(xlsx([ %w[Vorname Nachname], %w[Pierre Curie] ]), "liste.xlsx", "application/octet-stream")).call
    expect(result.rows).to eq([ { "first_name" => "Pierre", "last_name" => "Curie" } ])
  end

  it "refuse en entier un fichier trop gros, trop long, mal encodé, sans colonne Nom ou illisible" do
    refusal = ->(file) { described_class.new(file).call.fatal }
    expect(refusal.call(upload("Nom\n" + ("x" * 2.megabytes)))).to include("2 Mo")
    too_long = csv(Array.new(501) { |i| [ "", "N#{i}", "", "", "" ] })
    expect(refusal.call(upload(too_long))).to include("500")
    latin1 = "Nom\nM".b + [ 0xFC ].pack("C") + "ller\n".b # Windows-1252, pas UTF-8
    expect(refusal.call(upload(latin1))).to include("UTF-8")
    expect(refusal.call(upload("Prénom;Ville\nMarie;Paris\n"))).to include("Colonnes")
    expect(refusal.call(upload("PK\x03\x04pas un zip"))).to include("illisible")
  end

  it "refuse un XLSX piégé avant de l'ouvrir : bombe de décompression, macros, liens externes" do
    bomb = xlsx([ %w[Nom], %w[Curie] ], extra: { "xl/media/bombe.bin" => "\0" * 21.megabytes })
    expect(described_class.new(upload(bomb, "b.xlsx")).call.fatal).to include("compressé")
    expect(described_class.new(upload(xlsx([ %w[Nom] ], extra: { "xl/vbaProject.bin" => "x" }), "m.xlsm")).call.fatal).to include("macros")
    expect(described_class.new(upload(xlsx([ %w[Nom] ], extra: { "xl/externalLinks/externalLink1.xml" => "<x/>" }), "l.xlsx")).call.fatal).to include("liens")
  end

  describe "relecture b18" do
    it "refuse avant ouverture un XLSX portant une DTD ou des entités, sans erreur 500" do
      doctype = %(<?xml version="1.0"?><!DOCTYPE x [<!ENTITY a "aaaa"><!ENTITY b "&a;&a;&a;">]>) + sheet_xml([ %w[Nom], %w[&b;] ]).sub(/\A<\?xml[^>]*>/, "")
      expect(described_class.new(upload(xlsx([], extra: { "xl/worksheets/sheet1.xml" => doctype }), "d.xlsx")).call.fatal).to include("illisible")
    end

    it "refuse une valeur en cache commençant par une formule dans un XLSX" do
      result = described_class.new(upload(xlsx([ %w[Nom Entreprise], [ "Curie", "=cmd|' /C calc'!A0" ] ]), "f.xlsx")).call
      expect(result.errors).to eq([ { line: 2, fields: { "company" => "valeur refusée (formule)" } } ])
    end

    it "ne laisse aucun dossier temporaire roo derrière lui" do
      before = Dir.glob(File.join(Dir.tmpdir, "roo_*"))
      3.times { described_class.new(upload(xlsx([ %w[Nom], %w[Curie] ]), "t.xlsx")).call }
      expect(Dir.glob(File.join(Dir.tmpdir, "roo_*")) - before).to eq([])
    end

    it "accepte exactement 2 Mo et refuse un octet de plus" do
      head = "Nom\nCurie\n"
      exact = head + ("x" * (2.megabytes - head.bytesize)) # une seule ligne longue : refusée seule, pas le fichier
      expect(described_class.new(upload(exact)).call.fatal).to be_nil
      expect(described_class.new(upload(exact + "x")).call.fatal).to include("2 Mo")
    end
  end
end
