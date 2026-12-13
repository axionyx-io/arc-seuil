# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 P4-P5 (garde-fous de la mise en page : actions d'arrivée et de départ, langue, lien de
# confidentialité dans les DEUX orientations ; schéma fermé ; textes bornés sans URL ; contraste AA), décision d'Axionyx
# du 02/12 20h12 (couleur de marque jamais refusée en thème sombre : variante calculée, #1A56A0).
RSpec.describe KioskLayoutDocument do
  let(:base) { described_class.build }

  def problems(doc) = described_class.new(doc).problems

  def with(path_value)
    doc = base.deep_dup
    path_value.call(doc)
    doc
  end

  it "le document de départ est valide, et la version tirée du thème actuel aussi" do
    expect(problems(base)).to eq([])
    acme = create(:tenant, :acme)
    site = create(:site, tenants: [ acme ])
    expect(problems(described_class.from_theme(site.site_tenant_for(acme)))).to eq([])
  end

  it "schéma fermé : toute clé inconnue est refusée, à chaque niveau" do
    expect(problems(base.merge("script" => "x"))).to eq([ "keys:document" ])
    expect(problems(with(->(d) { d["theme"]["css"] = "body{}" }))).to include("keys:theme")
    expect(problems(with(->(d) { d["blocks"][0]["style"] = "position:fixed" }))).to include("keys:block")
    expect(problems(with(->(d) { d["orientations"]["portrait"]["x"] = 1 }))).to include("keys:layout:portrait")
    expect(problems(with(->(d) { d["blocks"][0]["kind"] = "iframe" }))).to include("kind:logo")
    expect(problems(with(->(d) { d["blocks"][0]["props"] = { "align" => "left; top:0" } }))).to include("props:logo")
    expect(problems(base.merge("schema" => 2))).to eq([ "schema" ])
  end

  it "refuse une tablette sans action d'arrivée et de départ, sans langue ou sans lien de confidentialité, dans CHAQUE orientation" do
    no_actions = with(->(d) { d["orientations"]["portrait"]["zones"]["main"].delete("actions") })
    expect(problems(no_actions)).to eq([ "missing_required:portrait:actions" ])
    no_privacy = with(->(d) { d["orientations"]["landscape"]["zones"]["footer"] = [] })
    expect(problems(no_privacy)).to eq([ "missing_required:landscape:privacy_link" ])
    expect(problems(with(->(d) { d["orientations"].delete("portrait") }))).to include("orientations")
  end

  it "plafonne zones et blocs, refuse un bloc placé deux fois, une zone absente du gabarit, un doublon unique" do
    spacers = (1..9).map { |i| { "id" => "sp#{i}", "kind" => "spacer" } }
    full = with(lambda { |d|
      d["blocks"].concat(spacers)
      d["orientations"]["landscape"]["zones"]["aside"] += spacers.first(2).pluck("id")
    })
    expect(problems(full)).to include("zone_full:landscape:aside:4")
    twice = with(->(d) { d["orientations"]["portrait"]["zones"]["footer"] << "actions" })
    expect(problems(twice)).to include("placed_twice:portrait")
    # Mêmes zones pour les 4 gabarits (DECISIONS 03h36) : une zone inconnue reste refusée.
    unknown_zone = with(->(d) { d["orientations"]["portrait"]["zones"]["header"] = [] })
    expect(problems(unknown_zone)).to include("zone:portrait:header")
    two_logos = with(->(d) { d["blocks"] << { "id" => "logo2", "kind" => "logo" } })
    expect(problems(two_logos)).to include("single:logo")
  end

  # Adresse web : plus refusée (V2 point 15, décision d'Axionyx du 08/12 06h47) ; la tablette rend tout lien en texte
  # suivi de son adresse (RichText::Translations.kiosk_html), rien n'est cliquable.
  it "borne les textes, refuse une langue inconnue ; une adresse web est acceptée" do
    long = with(->(d) { d["blocks"].find { |b| b["kind"] == "title" }["text"] = { "de" => "W" * 81 } })
    expect(problems(long)).to eq([ "text_length:title:80" ])
    url = with(->(d) { d["blocks"].find { |b| b["kind"] == "title" }["text"] = { "fr" => "Voir www.exemple.ch" } })
    expect(problems(url)).to eq([])
    it_locale = with(->(d) { d["blocks"].find { |b| b["kind"] == "title" }["text"] = { "it" => "Ciao" } })
    expect(problems(it_locale)).to eq([ "text_locale:title" ])
  end

  it "contraste clair : encre sur surface ≥ 4,5:1" do
    expect(problems(with(->(d) { d["theme"]["ink"] = "#9aa0a6" }))).to eq([ "contrast:ink_surface" ])
  end

  # Recontrôle d'Axionyx (02/12 20h31, BLOQUANT) et décision d'Axionyx : la couleur de marque n'est JAMAIS refusée en
  # clair non plus ; #ffd100, #f2a900, #ff8200 sont acceptées aujourd'hui (ADM-06) et le restent.
  describe "thème clair : couleurs de marque claires acceptées, variante calculée pour le bouton sur la carte" do
    %w[#ffd100 #f2a900 #ff8200].each do |brand|
      it "#{brand} : acceptée telle quelle ; variante ≥ 3:1 sur la carte claire, texte lisible dessus" do
        doc = with(->(d) { d["theme"]["primary"] = brand })
        expect(problems(doc)).to eq([])
        expect(ColorContrast.ratio(brand, "#ffffff")).to be < 3.0 # la couleur seule échouerait comme bouton sur la carte
        variant = described_class.new(doc).primary_light
        expect(ColorContrast.ratio(variant, "#ffffff")).to be >= 3.0
        expect(ColorContrast.readable_ratio(variant)).to be >= 4.5
        expect(ColorContrast.luminance(variant)).to be < ColorContrast.luminance(brand) # assombrie, même teinte
      end
    end

    it "aucune régression sur une entité existante : la version tirée de son thème est valide (#ffd100, #f2a900, #ff8200)" do
      acme = create(:tenant, :acme)
      site = create(:site, tenants: [ acme ])
      site_tenant = site.site_tenant_for(acme)
      %w[#ffd100 #f2a900 #ff8200].each do |brand|
        allow(site_tenant).to receive(:theme).and_return(colors: { primary: brand }, texts: {}, assets: {})
        document = described_class.from_theme(site_tenant)
        expect(document.dig("theme", "primary")).to eq(brand)
        expect(problems(document)).to eq([])
        expect(with_tenant(acme) { KioskLayout.new(site: site, document: document) }).to be_valid
      end
    end

    it "l'admin peut remplacer la variante claire ; une couleur non conforme est refusée" do
      doc = with(lambda { |d|
        d["theme"]["primary"] = "#ffd100"
        d["theme"]["primary_light"] = "#8a6d00"
      })
      expect(problems(doc)).to eq([])
      expect(problems(with(->(d) { d["theme"]["primary_light"] = "#ffee88" }))).to eq([ "contrast:primary_light" ])
    end

    it "une variante claire existe pour chacune des 4 096 couleurs" do
      steps = (0..15).map { |v| (v * 17).to_s(16).rjust(2, "0") }
      colors = steps.product(steps, steps).map { |r, g, b| "##{r}#{g}#{b}" }
      expect(colors.reject { |c| ColorContrast.light_variant(c) }).to eq([])
    end
  end

  describe "thème sombre : la couleur de marque n'est jamais refusée (décision du 02/12 20h12)" do
    it "#1A56A0 est accepté ; la tablette sombre utilise une variante éclaircie la plus proche, ≥ 4,5:1 sur la carte sombre" do
      doc = with(->(d) { d["theme"]["primary"] = "#1A56A0" })
      expect(problems(doc)).to eq([])
      expect(ColorContrast.ratio("#1a56a0", ColorContrast::DARK_CARD)).to be < 4.5 # la couleur telle quelle échouerait
      variant = described_class.new(doc).primary_dark
      expect(ColorContrast.ratio(variant, ColorContrast::DARK_CARD)).to be >= 4.5
      expect(ColorContrast.readable_ratio(variant)).to be >= 4.5
      expect(ColorContrast.luminance(variant)).to be > ColorContrast.luminance("#1a56a0") # éclaircie
      hue, saturation, = ColorContrast.to_hsl("#1a56a0")
      v_hue, v_saturation, = ColorContrast.to_hsl(variant)
      expect([ (v_hue - hue).abs, (v_saturation - saturation).abs ]).to all(be < 0.02) # même teinte, même saturation
      # La plus proche : un pas de moins ne suffit pas.
      _, _, lightness = ColorContrast.to_hsl(variant)
      closer = ColorContrast.from_hsl(hue, saturation, lightness - 0.006)
      expect(ColorContrast.dark_ok?(closer)).to be(false)
    end

    it "l'admin peut la remplacer par une autre couleur conforme ; une couleur non conforme est refusée" do
      chosen = with(lambda { |d|
        d["theme"]["primary"] = "#1A56A0"
        d["theme"]["primary_dark"] = "#7fb2ff"
      })
      expect(problems(chosen)).to eq([])
      expect(described_class.new(chosen).primary_dark).to eq("#7fb2ff")
      expect(problems(with(->(d) { d["theme"]["primary_dark"] = "#101010" }))).to eq([ "contrast:primary_dark" ])
      expect(problems(with(->(d) { d["theme"]["primary_dark"] = "bleu" }))).to eq([ "color:primary_dark" ])
    end

    it "une variante existe pour toute couleur de marque lisible en clair (balayage de 4 096 couleurs)" do
      steps = (0..15).map { |v| (v * 17).to_s(16).rjust(2, "0") }
      colors = steps.product(steps, steps).map { |r, g, b| "##{r}#{g}#{b}" }
      expect(colors.reject { |c| ColorContrast.dark_variant(c) }).to eq([])
    end
  end

  # Revue F-M2 : la tablette n'applique pas theme["surface"] ; le bouton est posé sur la carte
  # RÉELLE (#ffffff en clair, #2d3035 en sombre). La variante servie (produit) doit être celle que la tablette calcule
  # (lib/contrast.ts, empreintes de dark_variant.spec.ts), quelle que soit la surface écrite dans le document.
  describe "variantes servies = variantes de la tablette (parité produit / tablette)" do
    def served(primary, surface)
      doc = with(->(d) { d["theme"]["primary"] = primary; d["theme"]["surface"] = surface; d["theme"]["ink"] = surface == "#000000" ? "#ffffff" : "#1b1f24" })
      described_class.new(doc)
    end

    it "#ffd100 avec une surface noire : bouton clair #b09000 (carte blanche réelle), jamais #ffd100" do
      layout = served("#ffd100", "#000000")
      expect(layout.problems).to eq([])
      expect(layout.primary_light).to eq("#b09000")
      expect(ColorContrast.ratio(layout.primary_light, ColorContrast::LIGHT_CARD)).to be >= 3
    end

    it "sur les 4 096 couleurs, surface noire ou blanche : mêmes variantes que la tablette (empreintes TS)" do
      steps = (0..15).map { |v| format("%02x", v * 17) }
      colors = steps.product(steps, steps).map { |r, g, b| "##{r}#{g}#{b}" }
      %w[#000000 #ffffff].each do |surface|
        light = colors.map { |c| served(c, surface).primary_light.to_s }.join(",")
        dark = colors.map { |c| served(c, surface).primary_dark.to_s }.join(",")
        expect(Digest::SHA256.hexdigest(light)[0, 16]).to eq("7247d1a4f337352f")
        expect(Digest::SHA256.hexdigest(dark)[0, 16]).to eq("901f48fe66922806")
      end
    end
  end

  # Geste F a68c09ef (F-2) : mise en page enregistrée avant F (zones de départ de G) → zones et réglages de blocs de F ;
  # textes, thème et gabarits gardés ; tout autre document rendu tel quel.
  describe ".upgrade_legacy" do
    let(:legacy) do
      doc = base.deep_dup
      doc["orientations"]["landscape"]["template"] = "full_bleed"
      doc["blocks"].find { |b| b["id"] == "title" }["text"] = { "fr" => "Bienvenue" }
      doc["orientations"]["landscape"]["zones"] = described_class::LEGACY_ZONINGS.second.deep_dup
      doc["orientations"]["portrait"]["zones"] = described_class::LEGACY_ZONINGS.first.deep_dup
      doc
    end

    it "reprend les zones de F, garde textes et gabarits, reste valide" do
      upgraded = described_class.upgrade_legacy(legacy)
      expect(described_class.legacy?(legacy)).to be(true)
      expect(upgraded["orientations"].transform_values { |o| o["zones"] }).to eq(base["orientations"].transform_values { |o| o["zones"] })
      expect(upgraded["orientations"]["landscape"]["template"]).to eq("full_bleed")
      expect(upgraded["blocks"].find { |b| b["id"] == "title" }["text"]).to eq("fr" => "Bienvenue")
      expect(problems(upgraded)).to eq([])
      expect(legacy["orientations"]["portrait"]["zones"]).to eq(described_class::LEGACY_ZONINGS.first) # rien modifié en place
    end

    it "laisse tel quel un document de F ou modifié" do
      expect(described_class.upgrade_legacy(base)).to equal(base)
      moved = legacy.deep_dup
      moved["orientations"]["portrait"]["zones"]["main"] = %w[logo title actions language]
      expect(described_class.legacy?(moved)).to be(false)
    end
  end
end
