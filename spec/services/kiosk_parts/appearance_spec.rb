# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (part « appearance » de la publication, ADR-0031) ; décision 20h12 et contrôle F-B1 :
# une entité existante à couleur de marque claire publie sans rien changer.
RSpec.describe KioskParts::Appearance do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }

  it "est déclarée auprès de la publication" do
    expect(KioskPublication.parts[:appearance]).to eq(described_class)
  end

  %w[#ffd100 #f2a900 #ff8200].each do |color|
    it "fige le brouillon tiré du thème existant #{color}, publiable, avec ses variantes calculées" do
      with_tenant(acme) do
        acme.update!(colors: { "primary" => color }) # vraie donnée (aucun bouchon : il masquait la lecture des clés)
        part = described_class.preview(site_tenant)
        expect(part["layout"]["theme"]["primary"]).to eq(color)
        expect(ColorContrast.light_ok?(part["primary_light"], background: "#ffffff")).to be(true)
        expect(ColorContrast.dark_ok?(part["primary_dark"])).to be(true)
        expect(described_class.check(site_tenant)).to eq([])
      end
    end
  end

  it "reprend la couleur et le texte d'accueil RÉELS de l'entité sur le site (version n°1 sans perte)" do
    with_tenant(acme) do
      acme.update!(colors: { "primary" => "#7a1f1f" })
      site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bonjour chez Acme", "de" => "Grüezi" } })
      layout = described_class.preview(site_tenant)["layout"]
      expect(layout["theme"]["primary"]).to eq("#7a1f1f")
      expect(layout["blocks"].find { |b| b["kind"] == "title" }["text"]).to eq("fr" => "Bonjour chez Acme", "de" => "Grüezi")
    end
  end

  it "sert la part figée telle quelle sous « appearance »" do
    expect(described_class.serve({ "layout" => {} }, site_tenant)).to eq(appearance: { "layout" => {} })
  end

  it "traduit chaque code de problème, avec un repli qui garde le code" do
    I18n.with_locale(:de) do
      expect(described_class.message("missing_required:portrait:actions")).to eq("Pflichtblock fehlt im Format portrait: actions.")
      expect(described_class.message("inconnu:x")).to eq("Ungültiges Layout (inconnu:x).")
    end
  end

  # Revue f1 (02/12 22h53) : le retour arrière relit l'instantané repris avec les règles d'aujourd'hui, comme publish!
  # relit le brouillon ; rien n'est créé si la version reprise ne passerait plus.
  it "refuse de republier une version dont la mise en page ne passe plus les garde-fous (rien de créé)" do
    with_tenant(acme) do
      KioskPublication.publish!(site_tenant, author: nil)
      broken = KioskLayoutDocument.build.deep_dup
      broken["orientations"]["portrait"]["zones"]["main"].delete("actions")
      snapshot = { "schema" => KioskRelease::SCHEMA,
                   "parts" => { "appearance" => { "layout" => broken, "primary_light" => "#1f4e79", "primary_dark" => "#5e9cd6" } } }
      old = KioskRelease.create!(site: site, number: 99, snapshot: snapshot, state: "superseded",
                                 publish_at: 1.day.ago, published_at: 1.day.ago)
      expect { KioskPublication.restore!(old, by: nil) }
        .to raise_error(KioskPublication::Unpublishable, /portrait/)
      expect(KioskRelease.where(state: "published").count).to eq(1)
      expect(KioskRelease.maximum(:number)).to eq(99)
    end
  end
end
