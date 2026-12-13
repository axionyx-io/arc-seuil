# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : REC-09, REC-08, INT-04 (ordre d'Axionyx du 28/11, lot C) : ce que le jeu de
# démonstration montre au client après la remise à neuf.
RSpec.describe Seuil::Seeds::Showcase do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }

  def seed!(install: false) = expect { described_class.new.run(install:) }.to output(/Démo : 2 entités/).to_stdout
  def demo = Tenant.find_by!(slug: "demo")

  # Le réseau des invités ne porte plus le nom technique « Demo-Invites » ; le robot de paramétrage pose celui du
  # client par la fiche du site (donnees.json, sites[].wifi_ssid).
  it "nomme le réseau Wi-Fi des invités d'un nom neutre" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) { seed! }
    ssids = with_tenant(demo) { SiteTenant.where(tenant: demo).filter_map(&:wifi_ssid) }
    expect(ssids).to eq([ "Wi-Fi Invités" ])
  end

  # Trois alertes « toujours présent après l'heure prévue » arrivaient dans la boîte de démonstration. Un présent
  # du jeu a une fin prévue qui n'est pas encore passée à l'heure du passage : aucune alerte de dépassement le jour même.
  [ [ 9, 0 ], [ 11, 0 ], [ 15, 0 ], [ 17, 45 ] ].each do |hour, minute|
    it "ne crée aucune alerte de dépassement pour la journée en cours (passage de #{hour}:#{format('%02d', minute)})" do
      travel_to(zone.local(2026, 11, 12, 8, 5)) { seed! }
      travel_to(zone.local(2026, 11, 12, hour, minute)) do
        seed!
        Tenant.find_each do |tenant|
          with_tenant(tenant) do
            present = CheckIn.present.includes(:visit).select { |c| c.visit.announced? }
            expect(present.map { |c| OverstayAlert.expected_end(c) + 30.minutes }).to all(be > Time.current)
            expect(OverstayAlert.run!).to eq(0)
          end
        end
      end
    end
  end
end
