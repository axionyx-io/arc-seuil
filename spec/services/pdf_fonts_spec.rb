# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : URG-05 (liste d'urgence imprimable : tout nom s'imprime). G5 Axionyx du 14/11 12h49 : la
# police des idéogrammes fait partie de l'image (étage base du Dockerfile) ; cette spec ÉCHOUE si elle manque, jamais
# ignorée.
RSpec.describe PdfFonts do
  it "trouve une police des idéogrammes dans l'image et sait dessiner chinois, japonais, coréen et les autres écritures" do
    expect(described_class.cjk_path).to be_present # jamais ignorée : sans police, la liste d'urgence imprimerait « ? »
    print = described_class.apply!(Prawn::Document.new)
    expect(print.("王小明 山田太郎 김민준 Ελένη Анна Nguyễn")).to eq("王小明 山田太郎 김민준 Ελένη Анна Nguyễn")
    expect(print.("فاطمة")).to eq("\uFE94\uFEE4\uFEC3\uFE8E\uFED3") # liée, de droite à gauche
    expect(print).not_to be_missing
  end

  # Contrôle n4 étendu (16/11) : formes liées de l'arabe (persan et ourdou compris) et hébreu, dans la police normale ET
  # grasse ; aucune lettre ne retombe sur « ? ».
  it "dessine les formes liées de l'arabe et l'hébreu en normal et en gras, sans caractère manquant" do
    names = [ "فاطمة الزهراء", "محمد علي", "لا إله", "عبد الله بن سعيد", "پریسا چمران", "ژاله گلشیری", "یوسف کاظمی", "شریف ڈار", "שרה לוי", "דוד כהן" ]
    document = Prawn::Document.new
    print = described_class.apply!(document)
    printed = names.map { |name| print.(name) }
    expect(print).not_to be_missing
    expect(printed.join).not_to include("?")
    bold = document.find_font("DejaVu", style: :bold)
    expect(printed.join.delete(" ").each_char.reject { |char| bold.glyph_present?(char) }).to be_empty
  end

  # L'image de PRODUCTION part de RUBY_IMAGE (étage final, 4fa23ff), pas de base : la police doit y être installée, au
  # chemin que PdfFonts cherche en premier. Preuve à la construction : docker build --target production, puis
  # PdfFonts.cjk_path trouvé et un nom chinois imprimé sans « ? ».
  it "installe fonts-wqy-microhei dans l'étage de production final ET dans base, au chemin cherché en premier" do
    stages = File.read(Rails.root.join("Dockerfile")).split(/^FROM /).to_h { |stage| [ stage[/\A\S+ AS (\S+)/, 1], stage ] }
    expect(stages.fetch("production")).to include("fonts-wqy-microhei")
    expect(stages.fetch("base")).to include("fonts-wqy-microhei")
    expect(described_class::CJK_CANDIDATES.first).to eq("/usr/share/fonts/truetype/wqy/wqy-microhei.ttc")
    # ICU (formes liées de l'arabe, ordre de droite à gauche : BidiText), nommée et non reçue par dépendance (16/11).
    expect(stages.fetch("production")).to include("libicu72")
    expect(stages.fetch("base")).to include("libicu72")
    expect(BidiText::Icu.path).to end_with("libicuuc.so.72")
  end

  # Régression de 71ebe31 (bin/ci de la tête (e), 72 échecs) : la liste d'urgence VIDE s'imprime en italique ; les quatre
  # styles de chaque famille sont déclarés.
  it "imprime une liste vide (italique) et tous les styles, sans police inconnue" do
    site = build(:site, name: "Hall", time_zone: "Europe/Zurich")
    pdf = RosterPdf.new(title: "Liste d'urgence", site: site, generated_at: Time.current, headers: %w[Nom], rows: []).render
    expect(PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join).to include(I18n.t("exports.empty"))
    document = Prawn::Document.new
    described_class.apply!(document)
    %i[normal bold italic bold_italic].each { |style| document.text "王小明 Ελένη", style: style }
    expect(document.render).to start_with("%PDF")
  end
end
