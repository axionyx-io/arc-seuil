# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : DISP-04 (registre papier de secours, imprimable pour toute entité). Lot du 11/12, item 1 : le
# registre était écrit en Helvetica Windows-1252, un nom d'entité ou de site grec, cyrillique, arabe ou chinois
# s'imprimait « ? » sans le dire. Il passe par PdfFonts comme les autres PDF. Contre-épreuve : sur 14b9cc34, ces
# exemples échouent (« ????? » dans le texte extrait, aucun signalement).
RSpec.describe PaperRegisterPdf do
  def render(tenant_name, site_name, locale: :fr)
    tenant = build(:tenant, name: tenant_name)
    site = build(:site, name: site_name, time_zone: "Europe/Zurich")
    I18n.with_locale(locale) { described_class.new(site: site, tenant: tenant, retention_days: 30).render }
  end

  def text(pdf) = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n")

  it "imprime tels quels des noms grec, cyrillique et chinois, sans « ? » ni signalement" do
    printed = text(render("Ελληνική Εταιρεία", "Москва 王小明"))
    expect(printed).to include("Ελληνική Εταιρεία", "Москва", "王小明")
    expect(printed).not_to include("?")
    expect(printed).not_to include(I18n.t("paper_register.missing_glyphs", locale: :fr))
    expect(printed).to include(I18n.t("paper_register.headers", locale: :fr).first) # colonnes toujours là
  end

  it "imprime un nom arabe lié et de droite à gauche" do
    printed = text(render("Acme SA", "فاطمة"))
    expect(printed).to include("ﺔﻤﻃﺎﻓ") # formes liées, ordre visuel (comme RosterPdf)
    expect(printed).not_to match(/[آ-ي]/) # aucune lettre isolée
  end

  it "signale en tête, dans la langue du registre, un caractère qu'aucune police ne contient" do
    %i[fr de en].each do |locale|
      printed = text(render("Acme SA", "Hall \u{13000}", locale: locale))
      notice = I18n.t("paper_register.missing_glyphs", locale: locale)
      expect(printed.gsub(/\s+/, " ")).to include(notice[0, 40])
      expect(printed).to include("Hall ?")
    end
  end

  # Suivi d'Axionyx 07h04 (lu par Axionyx) : un nom arabe assez long pour passer à la ligne. Lignes lues glyphe par
  # glyphe, de haut en bas ; chacune lue de droite à gauche doit suivre l'ordre de saisie (la première ligne commence par
  # le premier mot), comme la liste d'urgence (roster_pdf_rtl_spec).
  context "with a right-to-left name on several lines" do
    let(:words) { %w[عبد الرحمن بن محمد بن عبد الله بن سعيد بن ناصر بن علي] * 6 }

    def read_rtl(text) = text.reverse.unicode_normalize(:nfkc)

    it "coupe un nom arabe long en gardant l'ordre des mots, la première ligne en haut" do
      tenant = build(:tenant, name: words.join(" "))
      site = build(:site, name: "مقر", time_zone: "Europe/Zurich")
      pdf = I18n.with_locale(:fr) { described_class.new(site: site, tenant: tenant, retention_days: 30).render }
      runs = PDF::Reader.new(StringIO.new(pdf)).pages.first.runs(merge: false).select { |run| run.text.match?(/[ءﹰ-ﻼ]/) }
      lines = runs.group_by { |run| run.y.round }.sort.reverse.map { |_y, line| read_rtl(line.sort_by(&:x).map(&:text).join) }
      expect(lines.size).to be >= 2 # le nom est bien coupé
      expect(lines.first).to start_with(words.first(4).join)
      expect(lines.join.delete("—")).to eq("#{words.join}مقر".delete(" ")) # tiret : glyphe seul, hors des runs arabes lus
    end
  end
end
