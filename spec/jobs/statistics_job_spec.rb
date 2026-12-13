# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-01, STA-04 (agrégats du jour du SITE) — revue 7f1de4b, LOW : « aujourd'hui » est le jour UTC
# du serveur ; pour un site à l'ouest d'UTC, la veille locale n'est pas finie à 3 h UTC, donc l'avant-veille est recalculée
# la nuit suivante et ses arrivées du soir ne sont jamais perdues.
RSpec.describe StatisticsJob, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "New York", time_zone: "America/New_York", tenants: [ acme ]) }

  it "recalcule l'avant-veille : une arrivée du soir local, après le passage de 3 h UTC, finit dans les agrégats" do
    day = Date.new(2026, 11, 10)
    arrive = lambda do |at|
      with_tenant(acme) do
        visit = create(:visit, site: site, scheduled_at: at, status: "left")
        create(:check_in, visit: visit, site: site, arrived_at: at, left_at: at + 20.minutes)
      end
    end
    arrive.call(site.zone.local(2026, 11, 10, 9, 0)) # le matin : le 10/11 a déjà ses agrégats au premier passage
    travel_to(Time.utc(2026, 11, 11, 3, 0)) { described_class.perform_now }
    expect(with_tenant(acme) { DailyStat.where(day: day).sum(:arrivals) }).to eq(1)
    arrive.call(site.zone.local(2026, 11, 10, 23, 30)) # 04:30 UTC le 11/11, après le passage de 3 h UTC
    travel_to(Time.utc(2026, 11, 12, 3, 0)) { described_class.perform_now }
    expect(with_tenant(acme) { DailyStat.where(day: day).sum(:arrivals) }).to eq(2)
  end
end
