# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : DISP-01 (calcul mensuel de la disponibilité en heures ouvrées, sonde externe)
RSpec.describe Seuil::Availability do
  let(:config) do
    { target_percent: 99.5, time_zone: "Europe/Zurich", business_days: [ 1, 2, 3, 4, 5 ], business_hours: [ "07:00", "19:00" ],
      probe_interval_seconds: 60, min_coverage_percent: 95.0, maintenance_notice_hours: 48, holidays: [ "2026-12-25" ] }
  end
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }

  # Une mesure réussie par minute ouvrée de décembre 2026, sauf les minutes données (échec) ou omises (sonde muette).
  def december(failing: [], missing: [])
    samples = []
    day = Date.new(2026, 12, 1)
    while day.month == 12
      if day.cwday <= 5 && day != Date.new(2026, 12, 25)
        minute = zone.local(day.year, day.month, day.day, 7)
        while minute < zone.local(day.year, day.month, day.day, 19)
          samples << described_class::Sample.new(at: minute.utc + 5, ok: !failing.include?(minute)) unless missing.include?(minute)
          minute += 60
        end
      end
      day += 1
    end
    samples
  end

  def minutes(from, count) = Array.new(count) { |i| from + (i * 60) }

  it "compte les seules minutes ouvrées du mois (22 jours ouvrés × 12 h, Noël férié) ; 100 % sans panne" do
    report = described_class.new(samples: december, config: config).report("2026-12")
    expect(report[:minutes][:business]).to eq(22 * 12 * 60)
    expect(report).to include(availability_percent: 100.0, status: "met", coverage_percent: 100.0)
  end

  it "une panne de 80 minutes en heures ouvrées manque la cible de 99,5 % ; 79 minutes la tiennent (seuil exact)" do
    start = zone.local(2026, 12, 8, 10)
    missed = described_class.new(samples: december(failing: minutes(start, 80)), config: config).report("2026-12")
    held = described_class.new(samples: december(failing: minutes(start, 79)), config: config).report("2026-12")
    expect([ missed[:status], held[:status] ]).to eq(%w[missed met])
    expect(missed[:incidents]).to eq([ { from: start.utc.iso8601, to: (start + 80.minutes).utc.iso8601, minutes: 80 } ])
  end

  it "une panne de nuit ou le week-end ne compte pas ; une panne qui enjambe la nuit fait deux incidents" do
    night = [ described_class::Sample.new(at: zone.local(2026, 12, 9, 2).utc, ok: false),
              described_class::Sample.new(at: zone.local(2026, 12, 12, 11).utc, ok: false) ]
    expect(described_class.new(samples: december + night, config: config).report("2026-12")[:availability_percent]).to eq(100.0)
    evening = minutes(zone.local(2026, 12, 9, 18, 50), 10) + minutes(zone.local(2026, 12, 10, 7), 5)
    report = described_class.new(samples: december(failing: evening), config: config).report("2026-12")
    expect(report[:incidents].pluck(:minutes)).to eq([ 10, 5 ])
  end

  it "maintenance annoncée 48 h avant : hors mesure ; annoncée trop tard : indisponibilité" do
    from = zone.local(2026, 12, 15, 12)
    window = { "from" => from.utc.iso8601, "to" => (from + 2.hours).utc.iso8601 }
    down = december(failing: minutes(from, 120))
    planned = described_class.parse_maintenances([ window.merge("announced_at" => (from - 3.days).utc.iso8601) ])
    late = described_class.parse_maintenances([ window.merge("announced_at" => (from - 2.hours).utc.iso8601) ])
    expect(described_class.new(samples: down, maintenances: planned, config: config).report("2026-12")).to include(status: "met", availability_percent: 100.0)
    expect(described_class.new(samples: december, maintenances: late, config: config).report("2026-12")[:status]).to eq("missed")
  end

  it "une sonde muette ne fabrique jamais un 100 % : sous 95 % de couverture, « mesure insuffisante »" do
    silent = (1..4).flat_map { |d| minutes(zone.local(2026, 12, d, 7), 720) }
    report = described_class.new(samples: december(missing: silent), config: config).report("2026-12")
    expect(report).to include(status: "insufficient_data")
    expect(report[:coverage_percent]).to be < 95
    expect(described_class.new(samples: [], config: config).report("2026-12")).to include(status: "insufficient_data", availability_percent: nil)
  end

  it "un échec dans une minute la rend indisponible même si une autre mesure de la minute a réussi" do
    minute = zone.local(2026, 12, 2, 9)
    extra = [ described_class::Sample.new(at: minute.utc + 30, ok: false) ]
    expect(described_class.new(samples: december + extra, config: config).report("2026-12")[:minutes][:down]).to eq(1)
  end

  it "lit le journal de la sonde (une ligne JSON par mesure) et compte les lignes illisibles" do
    io = StringIO.new(%({"at":"2026-12-01T08:00:05Z","ok":true,"ms":80,"check":"up","code":"200"}\nnimporte quoi\n\n) +
                      %({"at":"2026-12-01T08:01:05Z","ok":false}\n{"at":"x","ok":true}\n))
    journal = described_class.read_journal(io)
    expect(journal.samples.map(&:ok)).to eq([ true, false ])
    expect(journal.rejected).to eq(2)
  end

  # Revues de code et review de a56ada4 (MEDIUM) : une panne franche ne disparaît jamais de la mesure.
  it "un code « 000 » (injoignable) ou 5xx est indisponible même marqué « ok » ; une ligne illisible mais datée aussi" do
    lines = [ %({"at":"2026-12-01T08:00:05Z","ok":true,"code":"000"}), %({"at":"2026-12-01T08:01:05Z","ok":true,"code":"503"}),
              %({"at":"2026-12-01T08:02:05Z","ok":true,"code":"200"}), %({"at":"2026-12-01T08:03:05Z","ok":false,"ms":10000,"check":"up","code":00}) ]
    journal = described_class.read_journal(StringIO.new(lines.join("\n")))
    expect(journal.samples.map(&:ok)).to eq([ false, false, true, false ])
    expect(journal.rejected).to eq(1)
  end

  it "dix heures de panne franche un mardi de décembre : objectif manqué, lignes rejetées dans le rapport" do
    start = zone.local(2026, 12, 8, 8)
    outage = minutes(start, 600)
    journal_text = december.map do |sample|
      at = sample.at.iso8601
      outage.include?(sample.at.in_time_zone(zone) - 5) ? %({"at":"#{at}","ok":false,"ms":10000,"check":"up","code":00}) : %({"at":"#{at}","ok":true,"code":"200"})
    end.join("\n")
    journal = described_class.read_journal(StringIO.new(journal_text))
    report = described_class.new(samples: journal.samples, rejected: journal.rejected, config: config).report("2026-12")
    expect(report).to include(status: "missed", rejected_lines: 600)
    expect(report[:minutes][:down]).to eq(600)
  end

  it "la configuration livrée porte la cible du CDC (99,5 %) et des heures ouvrées valides" do
    expect(described_class.config).to include(target_percent: 99.5, time_zone: "Europe/Zurich")
    expect(described_class.config[:business_hours]).to all(match(/\A\d\d:\d\d\z/))
  end
end
