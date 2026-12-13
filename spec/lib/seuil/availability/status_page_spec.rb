# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : DISP-01 (page d'état de l'édition Cloud)
RSpec.describe Seuil::Availability::StatusPage do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:now) { zone.local(2026, 12, 9, 10, 30) }

  def sample(at, ok) = Seuil::Availability::Sample.new(at: at.utc, ok: ok)

  it "dit l'état courant d'après la dernière mesure, « inconnu » si la sonde se tait depuis plus de 5 minutes" do
    expect(described_class.new(samples: [ sample(now - 60, true) ], now: now).current).to eq("operational")
    expect(described_class.new(samples: [ sample(now - 60, false) ], now: now).current).to eq("outage")
    expect(described_class.new(samples: [ sample(now - 600, true) ], now: now).current).to eq("unknown")
  end

  it "rend une page statique sans script : état, trois mois, incidents et maintenances à venir, sans donnée personnelle" do
    maintenance = Seuil::Availability::Maintenance.new(from: now + 2.days, to: now + 2.days + 1.hour, announced_at: now)
    html = described_class.new(samples: [ sample(now - 120, false), sample(now - 60, false) ], maintenances: [ maintenance ], now: now).render
    expect(html).to include('data-state="outage"', 'data-month="2026-12"', 'data-month="2026-10"', "(2 min)", "11.12.2026 10:30")
    expect(html).not_to include("<script", "data-rejected")
  end

  it "à heure égale, un échec l'emporte sur une réussite quel que soit l'ordre du journal" do
    expect(described_class.new(samples: [ sample(now - 60, false), sample(now - 60, true) ], now: now).current).to eq("outage")
    expect(described_class.new(samples: [ sample(now - 60, true), sample(now - 60, false) ], now: now).current).to eq("outage")
  end

  it "affiche le nombre de lignes de mesure illisibles du journal" do
    html = described_class.new(samples: [ sample(now - 60, false) ], rejected: 3, now: now).render
    expect(html).to include('data-rejected="3"')
  end
end
