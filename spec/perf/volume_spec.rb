# frozen_string_literal: true

require "rails_helper"

# PERF-05 : 100 000 visites par entité sans perte de performance. Volume réglable (SEUIL_PERF_VISITS : 100 000 pour la
# recette, réduit dans bin/ci) ; chaque écran ou route clé est appelé 10 fois avec ce volume ; le 95e centile doit
# rester sous 500 ms (cible de PERF-03, appliquée aussi au back-office). Mesures versées à tmp/recette/perf_volume.json.
RSpec.describe "Performance : volume de données (PERF-05)", :midday, :perf, :roles, type: :request do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:count) { Integer(ENV.fetch("SEUIL_PERF_VISITS", 100_000)) }
  let(:limit_ms) { Integer(ENV.fetch("SEUIL_PERF_P95_MS", 500)) } # garde-fou plus large dans bin/ci (load_spec.rb)

  def p95(samples) = samples.sort[(samples.size * 0.95).ceil - 1]

  def measure(runs: 10)
    Array.new(runs) do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      yield
      expect(response.status).to be < 400
      ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
    end
  end

  it "tient les écrans et routes clés sous 500 ms au 95e centile avec le volume d'une entité" do
    map_groups!(acme)
    host = create(:user, login: "d.favre", name: "David Favre")
    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    with_tenant(acme) { PerfSeed.visits!(tenant: acme, site: site, host: host, visitor_type: type, count: count) }
    seeded = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    with_tenant(acme) { Statistics.catch_up! } # comme la nuit
    token = with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Perf", scopes: %w[read]) }.last
    sign_in("b.keller")
    results = {
      "registre du jour" => measure { get "/app/registry", params: { site: site.public_id }, as: :json },
      "présents" => measure { get "/app/presence", params: { site: site.public_id }, as: :json },
      "visites passées" => measure { get "/app/visits", params: { tab: "past" }, as: :json },
      "carnet (recherche)" => measure { get "/app/visitors", params: { q: "Nom42" }, as: :json },
      "statistiques 6 mois" => measure { get "/app/statistics", params: { range: "6m" }, as: :json },
      "journal" => measure { get "/app/audit_events", as: :json },
      "API annonces" => measure { get "/api/v1/announcements", headers: { "Authorization" => "Bearer #{token}" } },
      "aperçu de purge" => measure { get "/app/admin/retention_rules", as: :json }
    }
    report = results.transform_values { |samples| { "p95_ms" => p95(samples), "median_ms" => samples.sort[samples.size / 2] } }
    FileUtils.mkdir_p(Rails.root.join("tmp/recette"))
    File.write(Rails.root.join("tmp/recette/perf_volume.json"),
               JSON.pretty_generate("visits" => count, "seed_seconds" => seeded.round(1), "results" => report))
    slow = report.select { |_, r| r["p95_ms"] >= limit_ms }
    expect(slow).to eq({}), "p95 ≥ #{limit_ms} ms : #{slow}"
  end
end
