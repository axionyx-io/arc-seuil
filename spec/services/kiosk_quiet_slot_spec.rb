# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 P6 (créneau proposé à partir de la fréquentation réelle du site, avec sa raison ; jamais un
# chiffre inventé sans historique), A4 (aucune IA). Heures du SITE (Europe/Zurich), jamais celles du serveur.
RSpec.describe KioskQuietSlot do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, tenants: [ acme, globex ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  # Mercredi 2 décembre 2026, 10 h 05, heure du site.
  let(:now) { zone.local(2026, 12, 2, 10, 5) }

  # Arrivées de 8 h à `last` h, chaque mercredi des 8 dernières semaines (une ligne par jour).
  def busy_wednesdays(last:, tenant: acme, weeks: 8)
    with_tenant(tenant) do
      type = create(:visitor_type)
      host = create(:user)
      (1..weeks).each do |k|
        hours = Array.new(24) { |h| h.between?(8, last) ? 3 : 0 }
        create(:daily_stat, site: site, visitor_type: type, host_user: host, day: now.to_date - (7 * k), arrivals: hours.sum,
                            arrivals_by_hour: hours)
      end
    end
  end

  def propose(at: now) = described_class.new(site_tenant, now: at).call

  it "propose le premier quart d'heure après la dernière arrivée habituelle du jour, avec sa raison" do
    busy_wednesdays(last: 18)
    slot = propose
    expect(slot.at).to eq(zone.local(2026, 12, 2, 19, 0))
    expect(slot.as_json).to include(basis: "history", weekday: 3, weeks: 8, after_hour: 18, expected: 0.0)
  end

  it "évite une visite attendue à moins de 30 minutes" do
    busy_wednesdays(last: 18)
    with_tenant(acme) { create(:visit, site: site, scheduled_at: zone.local(2026, 12, 2, 19, 10)) } # 19 h, 19 h 15 et 19 h 30 trop près
    expect(propose.at).to eq(zone.local(2026, 12, 2, 19, 45))
  end

  it "sans historique, propose 20 h ce soir et le dit (basis default, aucun chiffre)" do
    slot = propose
    expect(slot.at).to eq(zone.local(2026, 12, 2, 20, 0))
    expect(slot.as_json).to include(basis: "default", weeks: 0, expected: nil)
  end

  it "après 19 h 45 sans historique, ne propose jamais une heure passée (demain 20 h au plus tard dans l'horizon)" do
    slot = propose(at: zone.local(2026, 12, 2, 21, 50))
    expect(slot.at).to be >= zone.local(2026, 12, 2, 22, 5)
    expect(slot.at).to be <= zone.local(2026, 12, 3, 21, 50)
  end

  it "ne lit pas les passages d'une entité voisine du même site (isolation)" do
    busy_wednesdays(last: 22, tenant: globex)
    expect(propose.basis).to eq("default")
  end

  it "jamais avant 15 minutes, toujours au quart d'heure" do
    busy_wednesdays(last: 9)
    slot = propose(at: zone.local(2026, 12, 2, 10, 7))
    expect(slot.at).to eq(zone.local(2026, 12, 2, 10, 30))
    expect(slot.at.min % 15).to eq(0)
  end
end
