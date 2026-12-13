# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : PERF-01, PERF-03, DISP-01
# (ordre d'Axionyx du 28/11, lot C) : écritures de plusieurs secondes sous charge sur la démo
# (2,5 à 3,2 s, 8 à 21 requêtes SQL, Active Record = 86 à 100 % du temps) et « Envoyer maintenant » d'un export
# programmé à 2,9 s (151 ms isolé). Cause mesurée : chaque
# COMMIT attendait le fsync du journal redo d'InnoDB sur un disque partagé et saturé (COMMIT max 152 s, fsync du redo
# max 212 s sur la démo) ; ni le verrou d'ancre du journal, ni le pool, ni un job en ligne, ni Solid Queue dans Puma.
# Décision d'Axionyx (28/11, 12h28) : le produit garde la durabilité complète (innodb_flush_log_at_trx_commit = 1,
# docker/mysql/my.cnf).
#
# Banc : 5 rôles en parallèle (un fil = une connexion, comme les fils Puma) écrivent par les chemins réels des
# contrôleurs : « Envoyer maintenant » (ScheduledExportsJob.send_now!, e-mail en file, journal), réglages de l'entité,
# création et mise à jour d'une visite, chacun journalisé ; chauffe hors mesure.
# Il tourne sur la configuration PRODUIT de la CI (valeur 1) : l'attente du fsync dépend du disque de la machine, pas du
# code (un INSERT a aussi attendu 1,6 s une extension de fichier juste après le rechargement du schéma, et 4 écritures
# derrière lui le verrou d'ancre) ; le banc borne donc ce qui relève du produit, stable sur un disque partagé :
# - temps HORS SQL (Ruby, attente d'une connexion du pool, job ou appel extérieur exécuté dans la requête) : 95e centile
#   < 500 ms (PERF-03 ; 1 s dans bin/ci) et « Envoyer maintenant » < 1 s. Un verrou tenu trop longtemps
#   naît de ce temps-là chez son titulaire (travail dans la transaction), compté ici ;
# - COMMIT par écriture ≤ 4 (aujourd'hui 3,7 : chacun est un fsync à attendre) et requêtes SQL par écriture ≤ 22 (19,0).
# Avec la surcouche de démonstration (valeur 2, mesurée par la spec), le temps TOTAL est tenu aux mêmes seuils.
# SEUIL_PERF_WRITES_P95_MS, SEUIL_PERF_SEND_NOW_MS pour régler. Rapport : tmp/recette/perf_ecritures.json.
RSpec.describe ScheduledExportsJob, ".send_now! (concurrence)", :perf do
  self.use_transactional_tests = false

  let(:roles) { 5 }
  let(:rounds) { 12 }
  let(:p95_limit_ms) { Integer(ENV.fetch("SEUIL_PERF_WRITES_P95_MS", 500)) }
  let(:statements_max) { 22 } # 19,0 mesuré (n_44_45_banc_ci.log)
  let(:send_now_limit_ms) { Integer(ENV.fetch("SEUIL_PERF_SEND_NOW_MS", 1000)) }
  let(:tenant) { create(:tenant, name: "Écritures #{SecureRandom.hex(3)}", slug: "ecritures-#{SecureRandom.hex(4)}") }
  let(:samples) { Concurrent::Array.new }
  let(:errors) { Concurrent::Array.new }
  let(:started_at) { now_ms }
  let(:sql) { Concurrent::Map.new } # fil → requêtes de l'écriture en cours [début de la requête, ms]

  def p95(values) = values.sort[(values.size * 0.95).ceil - 1]
  def now_ms = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
  def flush_setting = ActiveRecord::Base.connection.select_value("SELECT @@GLOBAL.innodb_flush_log_at_trx_commit").to_i

  # Une entité, un site, un type de visiteur, 5 administrateurs (stats.read) ayant chacun un export programmé.
  def install!
    ActsAsTenant.with_tenant(tenant) do
      users = Array.new(roles) { create(:user) }
      users.each { |u| create(:role_assignment, user: u, role: create(:role, :admin)) }
      { site: create(:site, tenants: [ tenant ]), type: create(:visitor_type), users: users, exports: users.map { |u| create(:scheduled_export, user: u) } }
    end
  end

  # Durée d'une écriture, ses COMMIT et sa requête la plus lente (abonné sql.active_record, par fil).
  def measure(kind)
    return yield if Thread.current[:perf_warming]

    sql[Thread.current] = []
    started = now_ms
    yield
    statements = sql.delete(Thread.current) || []
    commits = statements.select { |name, _| name.start_with?("COMMIT") }
    slowest = statements.max_by(&:last)
    elapsed = now_ms - started
    samples << { "kind" => kind, "at_ms" => started - started_at, "ms" => elapsed, "statements" => statements.size, "commits" => commits.size,
                 "commit_ms" => commits.sum(&:last).round(1), "outside_sql_ms" => (elapsed - statements.sum(&:last)).round(1),
                 "slowest" => slowest && [ slowest[0], slowest[1].round(1) ] }
  end

  # Chemins réels des contrôleurs : « Envoyer maintenant » (send_now!), réglages de l'entité, visite créée puis modifiée.
  def write!(env, index, round)
    user = env[:users][index]
    case (index + round) % 3
    when 0 then measure("send_now") { described_class.send_now!(env[:exports][index], tenant: tenant) }
    when 1
      measure("settings") do
        Tenant.find(tenant.id).touch
        Seuil::Audit.record("settings.changed", subject: tenant, after: { "n" => "#{index}-#{round}" })
      end
    else
      measure("visit") do
        visit = Visit.create!(site: env[:site], host_user: user, visitor_type: env[:type], scheduled_at: 1.day.from_now.change(hour: 10),
                              duration_min: 60, purpose: "Banc #{index}-#{round}", status: "expected")
        Seuil::Audit.record("visit.created", subject: visit)
        visit.update!(purpose: "Banc #{index}-#{round} (modifiée)")
        Seuil::Audit.record("visit.updated", subject: visit)
      end
    end
  end

  # Un fil par rôle, chacun sur sa connexion (comme un fil Puma), au rythme d'un utilisateur rapide.
  def run!(env)
    started_at # origine des temps « at_ms », posée avant les fils
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |event|
      sql[Thread.current] << [ event.payload[:sql].to_s.split.first(3).join(" "), event.duration ] if sql.key?(Thread.current)
    end
    Array.new(roles) do |index|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ActsAsTenant.with_tenant(tenant) do
            Current.set(user: env[:users][index]) do
              # Chauffe hors mesure (comme load_spec) : une écriture de chaque sorte, sur des tables que la suite vient
              # peut-être de recréer (spec/support/clean_database.rb) ; erreurs comptées.
              Thread.current[:perf_warming] = true
              3.times { |round| write!(env, index, round) }
              Thread.current[:perf_warming] = false
              rounds.times { |round| write!(env, index, round) && sleep(0.05 + (rand * 0.1)) }
            end
          end
        end
      rescue StandardError => e
        errors << "#{e.class}: #{e.message.first(120)}"
      end
    end.each(&:join)
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  def report
    times = samples.map { |s| s["ms"] }
    outside = samples.map { |s| s["outside_sql_ms"] }
    send_now = samples.select { |s| s["kind"] == "send_now" }
    {
      "flush_log_at_trx_commit" => flush_setting, "writes" => samples.size, "p50_ms" => times.sort[times.size / 2], "p95_ms" => p95(times),
      "max_ms" => times.max, "send_now_max_ms" => send_now.map { |s| s["ms"] }.max,
      "outside_sql_p95_ms" => p95(outside).round, "send_now_outside_sql_max_ms" => send_now.map { |s| s["outside_sql_ms"] }.max.round,
      "statements_per_write" => (samples.sum { |s| s["statements"] }.to_f / samples.size).round(1),
      "commit_share" => (samples.sum { |s| s["commit_ms"] } / times.sum.clamp(1, nil)).round(2),
      "commits_per_write" => (samples.sum { |s| s["commits"] }.to_f / samples.size).round(1),
      "slowest" => samples.max_by(8) { |s| s["ms"] }, "errors" => errors.to_a
    }
  end

  def publish(result)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette"))
    File.write(Rails.root.join("tmp/recette/perf_ecritures.json"), JSON.pretty_generate(result))
    puts JSON.pretty_generate(result.except("slowest")), "plus lentes : #{result['slowest'].map { |s| [ s['kind'], s['ms'], s['commit_ms'], s['slowest'] ] }.inspect}"
  end

  it "tient, hors temps de la base, 95e centile < 500 ms et « Envoyer maintenant » < 1 s pour 5 rôles qui écrivent en même temps" do
    allow(Seuil::Demo).to receive(:simulations_allowed?).and_return(true)
    run!(install!)
    result = report
    publish(result)
    expect(errors).to be_empty
    expect(samples.size).to eq(roles * rounds)
    expect(ActsAsTenant.with_tenant(tenant) { Seuil::Audit.verify(tenant) }).to include(ok: true)
    counts = result.values_at("commits_per_write", "statements_per_write")
    expect(counts).to satisfy { |commits, statements| commits <= 4.0 && statements <= statements_max },
                      "#{counts[0]} COMMIT (chacun un fsync à attendre) et #{counts[1]} requêtes SQL par écriture"
    expect(result["outside_sql_p95_ms"]).to be < p95_limit_ms, "hors SQL, 95e centile #{result['outside_sql_p95_ms']} ms"
    expect(result["send_now_outside_sql_max_ms"]).to be < send_now_limit_ms, "hors SQL, « Envoyer maintenant » #{result['send_now_outside_sql_max_ms']} ms"
    next unless result["flush_log_at_trx_commit"] == 2 # surcouche de démonstration : le temps total aussi

    expect(result["p95_ms"]).to be < p95_limit_ms, "95e centile #{result['p95_ms']} ms (COMMIT = #{result['commit_share']} du temps)"
    expect(result["send_now_max_ms"]).to be < send_now_limit_ms, "« Envoyer maintenant » au pire #{result['send_now_max_ms']} ms"
  end
end
