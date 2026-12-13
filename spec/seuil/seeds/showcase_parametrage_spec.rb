# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : ADM-01, ADM-02, ADM-03, ADM-06, ADM-11 (refonte visuelle 27/11, point 23 : l'entité de
# démonstration se paramètre PAR L'INTERFACE comme un client le ferait, puis le passage horaire `seuil:showcase` (xx:05)
# ne défait rien). Trous relevés : un site renommé ou réadressé à l'écran était recréé ou remis à son adresse d'origine,
# un kiosque renommé était recréé, et le nom affiché d'une personne de l'annuaire revenait à celui du jeu chaque heure.
RSpec.describe Seuil::Seeds::Showcase do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }

  def seed! = expect { described_class.new.run }.to output(/Démo : 2 entités, 3 sites, 3 kiosques, 11 utilisateurs/).to_stdout
  def demo = Tenant.find_by!(slug: "demo")

  it "garde l'entité, les sites et les kiosques renommés à l'écran, sans en recréer au passage suivant" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) { seed! }
    siege = Site.find_by!(name: "Siège")
    atelier = Site.find_by!(name: "Atelier")
    expect([ siege.public_id, atelier.public_id ]).to eq([ described_class.stable_site_id("hq"), described_class.stable_site_id("plant") ])
    # Ce que l'administrateur fait à l'écran (Entité, Sites, Kiosques) pour présenter une autre société fictive.
    demo.update!(name: "Présentation SA")
    siege.update!(name: "Siège — Rue des Essais 3", address: "Rue des Essais 3, 2720 Exempleville", time_zone: "Europe/Paris")
    atelier.update!(name: "Production — Les Champs", address: "Les Champs, 2720 Exempleville")
    siege.kiosks.sole.update!(name: "iPad entrée principale")
    counts = ActsAsTenant.without_tenant { [ Site.count, Kiosk.count, Visit.count ] }

    travel_to(zone.local(2026, 11, 12, 12, 5)) do # passage horaire de 12h05
      expect { described_class.new.run }.to output(/Démo : 2 entités, 3 sites, 3 kiosques/).to_stdout
    end

    expect(ActsAsTenant.without_tenant { [ Site.count, Kiosk.count ] }).to eq(counts.first(2))
    expect(demo.reload.name).to eq("Présentation SA")
    expect(siege.reload.attributes.slice("name", "address", "time_zone"))
      .to eq("name" => "Siège — Rue des Essais 3", "address" => "Rue des Essais 3, 2720 Exempleville", "time_zone" => "Europe/Paris")
    expect([ atelier.reload.name, siege.kiosks.pluck(:name) ]).to eq([ "Production — Les Champs", [ "iPad entrée principale" ] ])
    expect(Site.where(name: [ "Siège", "Atelier" ])).to be_empty
    expect(with_tenant(demo) { Visit.where(site: siege, scheduled_at: zone.local(2026, 11, 12).all_day).count }).to be > 0 # journée qui continue
  end

  it "reprend un site d'une démo déjà en place (identifiant aléatoire) par son nom, une seule fois" do
    old = create(:site, name: "Siège", address: "Ancienne adresse 1, 2000 Neuchâtel")
    travel_to(zone.local(2026, 11, 12, 11, 0)) { seed! }
    expect(old.reload.public_id).to eq(described_class.stable_site_id("hq"))
    expect(old.address).to eq("Ancienne adresse 1, 2000 Neuchâtel") # jamais réécrite
    expect(Site.where(name: "Siège").count).to eq(1)
  end

  it "ne remet pas le nom ni l'adresse d'une personne de l'annuaire changés par l'annuaire lui-même" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) { seed! }
    User.find_by!(login: "demo.hote").update!(name: "Hôte Fictif", email: "hote.fictif@entreprise.example", department: "Qualité")
    travel_to(zone.local(2026, 11, 12, 12, 5)) { seed! }
    expect(User.find_by!(login: "demo.hote").attributes.slice("name", "email", "department"))
      .to eq("name" => "Hôte Fictif", "email" => "hote.fictif@entreprise.example", "department" => "Qualité")
  end
end
