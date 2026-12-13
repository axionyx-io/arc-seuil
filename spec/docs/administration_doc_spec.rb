# frozen_string_literal: true

require "rails_helper"
require "json"

# Exigences couvertes : CDC §7.6 (guide d'administration livré avec captures et PDF ; aucun identifiant d'exigence
# cité : le guide décrit les écrans, il ne prouve pas leurs exigences, prouvées par leurs propres specs). Les liens, ancres
# et commandes du guide sont contrôlés par spec/docs/documentation_spec.rb ; ici :
#   - chaque écran des groupes « Pilotage » et « Administration » du menu (App.vue) a sa section « **Menu :** … › libellé » ;
#   - chaque capture citée existe, chaque PNG de docs/images/administration est cité, et aucun PNG ne porte de
#     métadonnée texte ou EXIF (aucune adresse ni nom de poste ne voyage avec l'image) ;
#   - aucun marqueur « À REPRENDRE » ;
#   - docs/administration.pdf est celui du texte et des captures actuels (empreinte du colophon ; bin/doc-pdf) ;
#   - le convertisseur refuse une construction qu'il ne sait pas rendre, rend l'italique, et suit les ancres de GitHub.
# Tout tourne en Ruby et passe tel quel dans le dépôt public (aucun test sauté). Que le guide sorte inchangé de l'export
# public se prouve à la remise (export à blanc, diff du Markdown source et exporté), pas ici : l'outillage d'export n'est
# ni dans les images (pas de Python) ni dans le dépôt public.
RSpec.describe "Guide d'administration : écrans, captures, PDF (CDC §7.6)", type: :task do
  let(:guide_path) { Rails.root.join(Seuil::DocPdf::SOURCE) }
  let(:guide) { guide_path.read }
  let(:images_dir) { Rails.root.join("docs/images/administration") }
  let(:cited) { guide.scan(Seuil::DocPdf::IMAGE).flatten }

  def menu_labels(group)
    app = Rails.root.join("app/frontend/app/App.vue").read
    fr = JSON.parse(Rails.root.join("app/frontend/locales/fr.json").read)
    app.scan(/label: t\("([a-z_.]+)"\),\s*icon: "[a-z]+",\s*group: "#{group}"/).flatten.map { |key| fr.dig(*key.split(".")) }
  end

  it "décrit chaque écran des menus Pilotage et Administration (ligne « **Menu :** groupe › écran »)" do
    menus = guide.scan(/^\*\*Menu :\*\* (Pilotage|Administration) › ([^(\n]+?)(?: \(|\.$)/)
    expected = menu_labels("supervision").map { |l| [ "Pilotage", l ] } + menu_labels("admin").map { |l| [ "Administration", l ] }
    expect(expected.size).to eq(18)
    expect(expected - menus).to eq([])
  end

  it "cite chaque capture une fois au moins, et chaque capture citée existe" do
    expect(cited).to all(start_with("images/administration/"))
    on_disk = Dir[images_dir.join("*.png")].map { |f| "images/administration/#{File.basename(f)}" }
    expect(cited.uniq - on_disk).to eq([])
    expect(on_disk - cited).to eq([])
  end

  it "ne laisse aucune métadonnée texte ni EXIF dans les captures" do
    chunks = Dir[images_dir.join("*.png")].to_h do |file|
      data = File.binread(file)
      found = []
      pos = 8
      while pos + 8 <= data.bytesize
        length, type = data.byteslice(pos, 8).unpack("Na4")
        found << type if %w[tEXt iTXt zTXt eXIf tIME].include?(type)
        pos += 12 + length
      end
      [ File.basename(file), found ]
    end
    expect(chunks.reject { |_, found| found.empty? }).to eq({})
  end

  it "ne garde aucun marqueur « À REPRENDRE »" do
    expect(guide.lines.each_with_index.select { |line, _| line.include?("À REPRENDRE") }.map { |_, i| i + 1 }).to eq([])
  end

  it "a un PDF à jour du texte et des captures (bin/doc-pdf)" do
    pdf = Rails.root.join(Seuil::DocPdf::TARGET)
    expect(pdf).to exist
    expect(Seuil::DocPdf.pdf_current?(pdf.to_s, guide)).to be(true), "docs/administration.pdf périmé : lancez bin/doc-pdf"
  end

  it "détecte un PDF périmé (contrôle négatif)" do
    expect(Seuil::DocPdf.pdf_current?(Rails.root.join(Seuil::DocPdf::TARGET).to_s, "#{guide}\nligne ajoutée")).to be(false)
  end

  it "rend le guide entier, avec les ancres de GitHub" do
    doc = Seuil::DocPdf.new(guide)
    expect { doc.body }.not_to raise_error
    expect(doc.body).to include(%(id="changer-dentité"), %(id="1-mise-en-service-pas-à-pas"))
    expect(Seuil::DocPdf.slug("Connexion unique Microsoft Entra ID, OIDC ou SAML (INT-09)"))
      .to eq("connexion-unique-microsoft-entra-id-oidc-ou-saml-int-09")
  end

  it "rend l'italique des deux formes, sans toucher un mot à soulignés" do
    html = Seuil::DocPdf.new("Un *mot* et _un autre_ ; le compte platform_fallback, 2 * 3 * 4.\n").body
    expect(html).to include("<em>mot</em>", "<em>un autre</em>", "platform_fallback", "2 * 3 * 4")
    expect(html).not_to match(/(?<![\w*])\*mot\*|_un autre_/)
  end

  it "refuse ce qu'il ne sait pas rendre, au lieu de le rendre de travers" do
    expect { Seuil::DocPdf.new("- a\n  - b\n").body }.to raise_error(Seuil::DocPdf::Unsupported, /imbriquée/)
    expect { Seuil::DocPdf.new("```\ncode\n```\n").body }.to raise_error(Seuil::DocPdf::Unsupported)
    expect { Seuil::DocPdf.new("| a |\n| b |\n").body }.to raise_error(Seuil::DocPdf::Unsupported, /séparation/)
  end
end
