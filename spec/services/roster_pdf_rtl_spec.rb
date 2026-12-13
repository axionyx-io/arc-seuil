# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : URG-05 (liste d'urgence imprimable : tout nom lisible), URG-06 (rapport post-évacuation, même
# PDF). Décision d'Axionyx du 16/11 19h02 : un nom arabe ou hébreu s'imprime lié et de droite à gauche, au lieu de lettres
# isolées de gauche à droite ; latin, CJK et textes sans écriture de droite à gauche inchangés. Contre-épreuve : sur
# 5ee848c0, le PDF garde les lettres arabes de base (U+0622-U+064A) dans l'ordre de saisie, et ces exemples échouent.
RSpec.describe RosterPdf do
  let(:site) { build(:site, name: "Hall", time_zone: "Europe/Zurich") }
  let(:base_letters) { /[\u0622-\u064A]/ }
  let(:joined_forms) { /[\uFE70-\uFEFC]/ }

  def render(rows, headers: %w[Nom Entreprise])
    described_class.new(title: "Liste d'urgence", site: site, generated_at: Time.current, headers: headers, rows: rows).render
  end

  def lines(pdf) = PDF::Reader.new(StringIO.new(pdf)).pages.flat_map { |page| page.text.split("\n") }

  # Ce qu'un lecteur lit, de droite à gauche, ramené aux lettres de base : le nom tel qu'il a été saisi.
  def read_rtl(text) = text.reverse.unicode_normalize(:nfkc)

  it "imprime un nom arabe en formes liées, dans l'ordre visuel de droite à gauche" do
    text = lines(render([ [ "فاطمة الزهرا\u0621", "Acme SA" ] ])).join("\n")
    expect(text).not_to match(base_letters)
    # ف initiale, ا finale, ط initiale, م médiane, ة finale ; puis ا isolée, ل initiale, ز finale, ه initiale, ر finale, ا isolée.
    expect(text).to include("\u0621\uFE8D\uFEAE\uFEEB\uFEB0\uFEDF\uFE8D \uFE94\uFEE4\uFEC3\uFE8E\uFED3")
    expect(read_rtl(text[/[\u0621\uFE70-\uFEFC][\u0621\uFE70-\uFEFC ]*[\uFE70-\uFEFC]/])).to eq("فاطمة الزهرا\u0621")
  end

  it "lie lam-alif en une ligature et imprime l'hébreu de droite à gauche" do
    text = lines(render([ [ "لا إله", "שרה לוי" ] ])).join("\n")
    expect(text).to include("\uFEFB") # ligature lam-alif isolée
    expect(text).to include("יול הרש")
    expect(text).not_to include("שרה לוי")
  end

  it "garde un texte latin dans un nom arabe à l'endroit, parenthèses en miroir comprises" do
    text = lines(render([ [ "محمد علي (Acme SA)", "Globex SA" ] ])).join("\n")
    expect(text).to include("(Acme SA) \uFEF2\uFEE0\uFECB \uFEAA\uFEE4\uFEA4\uFEE3")
  end

  it "met la première ligne d'un nom arabe coupé en haut, en commençant par son premier mot" do
    words = %w[عبد الرحمن بن محمد بن عبد الله بن سعيد بن ناصر بن علي] * 4
    headers = %w[Entité Nom Entreprise Hôte Arrivée État]
    pdf = render([ [ "Acme SA", words.join(" "), "Acme SA", "A. Martin", "08:00", "Non retrouvé" ] ], headers: headers)
    # Lignes lues glyphe par glyphe, de haut en bas (page.text fond les glyphes étroits qui se touchent).
    runs = PDF::Reader.new(StringIO.new(pdf)).pages.first.runs(merge: false).select { |run| run.text.match?(/[\u0621\uFE70-\uFEFC]/) }
    arabic = runs.group_by { |run| run.y.round }.sort.reverse.map { |_y, line| line.sort_by(&:x).map(&:text).join }
    expect(arabic.size).to be >= 2 # le nom est bien coupé
    read = arabic.map { |line| read_rtl(line) } # espaces non lus glyphe par glyphe : comparaison sans espace
    expect(read.first).to start_with(words.first(4).join)
    expect(read.join).to eq(words.join)
  end

  # G5 Axionyx de de424dbe (MEDIUM) : la liste d'urgence n'échoue jamais ; ICU en erreur = nom logique, lettres isolées,
  # et un avertissement sans le nom.
  it "imprime le nom non mis en forme, sans erreur, quand ICU échoue, et le journalise sans le nom" do
    allow(BidiText).to receive(:icu).and_raise(ArgumentError, "ICU : erreur 1")
    allow(Rails.logger).to receive(:warn)
    text = lines(render([ [ "فاطمة الزهراء", "Acme SA" ] ])).join("\n")
    expect(text).to include("فاطمة الزهراء")
    expect(text).not_to include("?")
    expect(Rails.logger).to have_received(:warn).with(/ArgumentError, texte de 13 caractères/).at_least(:once)
    expect(Rails.logger).not_to have_received(:warn).with(/فاطمة/)
  end

  it "ne change rien aux noms latins, CJK, grecs, cyrilliques et aux textes de gauche à droite qui contiennent de l'arabe" do
    names = [ "Marie Curie", "王小明", "山田太郎", "김민준", "Ελένη Παπαδοπούλου", "Анна Петрова", "Thị Hương Nguyễn", "Zoë O'Brien-Müller" ]
    print = PdfFonts.apply!(Prawn::Document.new)
    names.each { |name| expect(print.line(name)).to eq(BidiText::Line.new(name, false)) }
    expect(lines(render(names.map { |name| [ name, "Acme SA" ] })).join("\n")).to include(*names)
    mixed = print.line("Acme SA — فاطمة")
    expect(mixed.rtl?).to be(false)
    expect(mixed.text).to eq("Acme SA — \uFE94\uFEE4\uFEC3\uFE8E\uFED3")
  end
end
