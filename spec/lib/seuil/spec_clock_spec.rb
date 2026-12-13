# frozen_string_literal: true

require "rails_helper"
require "open3"

# Exigences couvertes : outillage de la CI (passe ciblée à 23:55 et 00:05, heure de Zurich ; ordre d'Axionyx du 28/11,
# 20h29). Horloge globale SEUIL_SPEC_NOW de spec/support/global_clock.rb : posée, chaque exemple commence à cet instant
# et le temps avance ; absente, rien ne change.
RSpec.describe Seuil::SpecClock do
  describe ".target_from_env" do
    it "rend nil sans variable (ou vide) et l'instant exact avec décalage" do
      expect(described_class.target_from_env({})).to be_nil
      expect(described_class.target_from_env("SEUIL_SPEC_NOW" => " ")).to be_nil
      expect(described_class.target_from_env("SEUIL_SPEC_NOW" => "2031-01-07T23:55:00+01:00"))
        .to eq(Time.utc(2031, 1, 7, 22, 55))
    end

    it "refuse un instant sans décalage (son heure dépendrait du fuseau du banc)" do
      expect { described_class.target_from_env("SEUIL_SPEC_NOW" => "2031-01-07T23:55:00") }
        .to raise_error(ArgumentError, /AVEC décalage/)
      expect { described_class.target_from_env("SEUIL_SPEC_NOW" => "mardi soir") }.to raise_error(ArgumentError)
    end
  end

  # Processus séparé : la variable posée ne touche jamais l'horloge de la suite en cours.
  it "variable posée : l'exemple commence à l'instant donné, le temps avance, travel_to garde sa propre heure" do
    probe = <<~RUBY
      require "active_support/all"
      require "active_support/testing/time_helpers"
      require "rspec/core"
      module BrowserClockHelpers; end
      load "spec/support/global_clock.rb"
      Time.zone = "UTC"
      include ActiveSupport::Testing::TimeHelpers
      Seuil::SpecClock.starting_at(SEUIL_SPEC_NOW) do
        start = Time.current
        puts "start=\#{start.iso8601} today=\#{Date.today} datetime=\#{DateTime.now.to_time.utc.iso8601} new=\#{Time.new.utc.iso8601}"
        sleep 1.2
        puts "flows=\#{(Time.current - start).round(1) >= 1.0}"
        travel_to(Time.utc(2030, 6, 1, 12)) { puts "own=\#{Time.current.iso8601}" }
        puts "back=\#{(Time.current - start).abs < 10}"
      end
      puts "after=\#{(Time.now - Seuil::SpecClock.real_now).abs < 2}"
    RUBY
    out, status = Open3.capture2e({ "SEUIL_SPEC_NOW" => "2031-01-07T23:55:00+01:00" }, "ruby", "-rbundler/setup", "-e", probe,
                                  chdir: Rails.root.to_s)
    expect(status).to be_success, out
    expect(out).to include("start=2031-01-07T22:55:0") # 23:55 à Zurich ; l'exemple démarre dans la seconde
    expect(out).to include("today=2031-01-07", "datetime=2031-01-07T22:55:0", "new=2031-01-07T22:55:0")
    expect(out).to include("flows=true", "own=2030-06-01T12:00:00Z", "back=true", "after=true")
  end

  if SEUIL_SPEC_NOW
    it "dans la passe : chaque exemple commence à SEUIL_SPEC_NOW (serveur), puis avance" do
      expect(Time.current).to be_within(30.seconds).of(SEUIL_SPEC_NOW)
      expect(Time.current).to be >= SEUIL_SPEC_NOW
      expect(Date.current).to eq(SEUIL_SPEC_NOW.utc.to_date)
    end

    it "dans la passe : :midday garde SA propre heure (midi à Zurich, le jour de la passe ou le lendemain dès 23 h)", :midday do
      zurich = Time.current.in_time_zone("Europe/Zurich")
      expect(zurich.hour).to eq(12)
      pass = SEUIL_SPEC_NOW.in_time_zone("Europe/Zurich")
      expect(zurich.to_date).to eq(pass.hour >= 23 ? pass.to_date + 1 : pass.to_date) # dès 23 h : midi du lendemain
    end

    # Date de la page décalé comme le serveur, sans toucher performance ni les minuteries (service worker, PERF-02).
    it "dans la passe : la page du navigateur part de l'heure du serveur, performance intact", type: :system do
      visit "/app"
      values = page.driver.with_playwright_page do |playwright|
        playwright.evaluate("() => [Date.now(), new Date().getTime(), new Date(0).getTime(), typeof Date(), performance.getEntriesByType('resource').length + performance.getEntriesByType('navigation').length]")
      end
      expect(Time.at(values[0] / 1000.0)).to be_within(30.seconds).of(Time.current)
      expect(Time.at(values[1] / 1000.0)).to be_within(30.seconds).of(Time.current)
      expect(values[2..]).to eq([ 0, "string", values[4] ])
      expect(values[4]).to be_positive
    end
  else
    it "sans la variable : rien n'est installé, l'horloge est la vraie" do
      expect(Time).not_to respond_to(:__seuil_real_now)
      expect(Time.current).to be_within(2.seconds).of(described_class.real_now)
    end
  end
end
