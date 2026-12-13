# frozen_string_literal: true

require "rails_helper"

# PERF-01, PERF-02, PERF-03, PERF-04 sous charge (Q-L3-14) : 20 kiosques simultanés (4 par site en référence, testé à
# 20) sans dégradation, sur deux entités, sans fuite (« 4 kiosques iPad en parallèle pour deux entités », CDC §11.1) :
# - 16 tablettes HTTP (jeton d'appareil) au rythme d'un hall réel (état et recherche d'hôte toutes les 3 s environ,
#   arrivée toutes les 9 s pour Acme) et un client de l'API (PERF-03 : p95 < 500 ms) ;
# - 4 navigateurs iPad émulés (Playwright, deux par entité) qui rejouent le parcours « sans rendez-vous » en boucle :
#   premier affichage < 2 s et changement d'écran < 300 ms au 95e centile (PERF-02), aucune trace de l'autre entité ;
# - un poste d'accueil Acme ouvert sur « Sur site » (temps réel, Solid Cable) : chaque arrivée d'un navigateur Acme y
#   apparaît en moins de 5 s (PERF-04), aucune personne de Globex n'y paraît.
# Vrai serveur Puma (comme livré : un processus, 5 fils), hors transaction de test. Chauffe hors mesure pour les
# tablettes HTTP. Durée réglable (SEUIL_PERF_SECONDS : 600 pour la recette, réduite dans bin/ci) ; seuils du CDC en
# recette, garde-fous plus larges dans bin/ci (machine partagée) : SEUIL_PERF_P95_MS, SEUIL_PERF_SCREEN_MS,
# SEUIL_PERF_PAINT_MS, SEUIL_PERF_PRESENCE_MS ; erreurs et fuites bloquantes à zéro partout. Rapport :
# tmp/recette/perf_load.json. Le journal (ajout seul) garde ses entités : un processus par fichier de spec/perf.
RSpec.describe "Performance : 20 kiosques, API et poste d'accueil en parallèle (PERF-01 à 04)", :perf, :realtime, :roles,
               type: :system do
  self.use_transactional_tests = false

  let(:seconds) { Integer(ENV.fetch("SEUIL_PERF_SECONDS", 600)) }
  # Seuil du CDC (PERF-03) en recette ; bin/ci, sur une machine partagée et 15 s seulement, garde un garde-fou large
  # (SEUIL_PERF_P95_MS) : la latence y dépend de la charge voisine, erreurs et fuites restent bloquantes à zéro.
  let(:limit_ms) { Integer(ENV.fetch("SEUIL_PERF_P95_MS", 500)) }
  let(:screen_limit_ms) { Integer(ENV.fetch("SEUIL_PERF_SCREEN_MS", 300)) }
  let(:paint_limit_ms) { Integer(ENV.fetch("SEUIL_PERF_PAINT_MS", 2000)) }
  let(:presence_limit_ms) { Integer(ENV.fetch("SEUIL_PERF_PRESENCE_MS", 5000)) }
  let(:http_tablets) { 16 }

  def p95(samples) = samples.empty? ? 0 : samples.sort[(samples.size * 0.95).ceil - 1]

  # Deux entités, un site chacune, un type « visiteur », règlements désactivés (l'arrivée ne demande pas de
  # signature), un jeton d'API et un hôte Acme.
  def install!
    acme = create(:tenant, :acme)
    globex = create(:tenant, :globex)
    map_groups!(acme)
    map_groups!(globex)
    sites = { acme => create(:site, name: "Acme — siège", tenants: [ acme ]), globex => create(:site, name: "Globex — siège", tenants: [ globex ]) }
    types = sites.keys.to_h { |tenant| [ tenant, ActsAsTenant.with_tenant(tenant) { VisitorType.install_defaults!.find { |t| t.key == "visitor" } } ] }
    [ acme, globex ].each { |tenant| ActsAsTenant.with_tenant(tenant) { Policy.update_all(active: false) } } # rubocop:disable Rails/SkipsModelValidations
    token = ActsAsTenant.with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Perf", scopes: %w[read]) }.last
    { acme: acme, globex: globex, sites: sites, type: types[acme], token: token, host: TenantDirectory.host_token("d.favre", acme) }
  end

  # 16 tablettes HTTP activées, alternativement Acme et Globex ; chacune refuse toute réponse citant l'autre entité.
  def activate_tablets!(env, base)
    Array.new(http_tablets) do |i|
      tenant = i.even? ? env[:acme] : env[:globex]
      other = tenant == env[:acme] ? env[:globex] : env[:acme]
      code = create(:kiosk, site: env[:sites][tenant], name: "Tablette #{i}").issue_activation_code!
      client = PerfTabletClient.new(base, [ other.name, other.public_id ])
      # Une tablette = un appareil = une adresse (la limite d'activation est de 10 par minute et par adresse).
      client.request(:post, "/kiosk/activate", { code: code }, headers: { "X-Forwarded-For" => "10.20.0.#{i + 1}" })
      [ client, tenant ]
    end
  end

  # Usage réel d'une tablette : état et recherche d'hôte toutes les 3 s, arrivée toutes les 9 s (Acme).
  def tablet_loop(client, tenant, index, env, running)
    rng = Random.new(index)
    sleep(index * 0.15) # démarrages étalés, comme des visiteurs réels
    tick = 0
    while running.call
      client.request(:get, "/kiosk/state")
      client.request(:post, "/kiosk/hosts", { tenant: tenant.public_id, q: "fav" })
      if tenant == env[:acme] && (tick % 3).zero?
        client.request(:post, "/kiosk/check_ins", { tenant: tenant.public_id, visitor_type: env[:type].public_id, host: env[:host],
                                                    answers: { first_name: "Visiteur", last_name: "Charge#{index}-#{tick}" } })
      end
      tick += 1
      sleep(rng.rand(2.5..3.5)) # rythme d'un hall réel : les tablettes ne se calent pas les unes sur les autres
    end
  end

  def api_loop(api, token, running)
    while running.call
      api.request(:get, "/api/v1/sites", headers: { "Authorization" => "Bearer #{token}" })
      api.request(:get, "/api/v1/announcements", headers: { "Authorization" => "Bearer #{token}" })
      sleep 0.5
    end
  end

  # Chauffe hors mesure : un cycle complet par tablette (état, recherche d'hôte, arrivée pour Acme), en parallèle,
  # comme des tablettes déjà en service quand la période mesurée commence ; les premières requêtes de chaque chemin et
  # de chaque appareil (démarrage à froid) sont exclues des échantillons, erreurs et fuites restent comptées.
  def warm_up!(tablets, api, env)
    tablets.each_with_index.map do |(client, tenant), i|
      Thread.new do
        client.request(:get, "/kiosk/state")
        client.request(:post, "/kiosk/hosts", { tenant: tenant.public_id, q: "fav" })
        next unless tenant == env[:acme]

        client.request(:post, "/kiosk/check_ins", { tenant: tenant.public_id, visitor_type: env[:type].public_id, host: env[:host],
                                                    answers: { first_name: "Visiteur", last_name: "Chauffe#{i}" } })
      end
    end.each(&:join)
    api.request(:get, "/api/v1/sites", headers: { "Authorization" => "Bearer #{env[:token]}" })
    api.request(:get, "/api/v1/announcements", headers: { "Authorization" => "Bearer #{env[:token]}" })
    (tablets.map(&:first) + [ api ]).each(&:start_measuring!)
  end

  # 4 navigateurs iPad (deux par entité), activés comme une vraie tablette ; tous sur le serveur de la charge.
  def start_browsers!(env)
    hosts = { env[:acme] => [ "Fav", "David Favre" ], env[:globex] => [ "Mei", "Gian Meier" ] }
    Array.new(4) do |i|
      tenant = i.even? ? env[:acme] : env[:globex]
      session = Capybara::Session.new(:ipad_landscape, Rails.application)
      browser = PerfKioskBrowser.new(session, tenant: tenant, other_tenant: tenant == env[:acme] ? env[:globex] : env[:acme],
                                              host_query: hosts[tenant][0], host_name: hosts[tenant][1], label: "Ipad#{i}")
      browser.activate!(create(:kiosk, site: env[:sites][tenant], name: "iPad #{i}").issue_activation_code!)
      [ browser, tenant, session ]
    end
  end

  # Poste d'accueil Acme (réception) sur « Sur site », connecté au WebSocket.
  def start_desk!
    desk = Capybara::Session.new(:playwright, Rails.application)
    desk.visit("/app")
    desk.fill_in("Identifiant", with: "a.martin")
    desk.fill_in("Mot de passe", with: SignInHelpers::FAKE_PASSWORDS.fetch("acme"))
    desk.click_button("Continuer")
    desk.within("nav.sidebar") { desk.click_link("Sur site") } # menu principal (l'accueil a aussi cette action)
    desk.find("[data-testid='presence-count'][data-live='true']", wait: 20)
    desk
  end

  # Parcours en boucle, un visiteur toutes les 7 à 12 s environ par tablette (bien au-delà d'un hall réel) : sous la
  # limite de 10 arrivées par minute et par appareil (rack_attack.rb), qu'un rythme de 2 à 4 s dépassait (429 sur
  # /kiosk/check_ins relevés par le robot, recette du 24/10).
  def browser_loop(browser, index, running, presence)
    rng = Random.new(100 + index)
    number = 0
    while running.call
      browser.journey!(number += 1, on_arrival: presence)
      sleep(rng.rand(6.0..10.0))
    end
  end

  # Le poste relit la liste « Sur site » toutes les 200 ms : délai entre le clic sur l'hôte et l'apparition (PERF-04).
  def desk_loop(desk, pending, measures, leaks, finished)
    until finished.call && pending.empty?
      text = desk.evaluate_script("document.querySelector('[data-testid=presence-rows]')?.innerText || ''")
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      leaks << "poste : Globex" if text.include?("Globex")
      pending.each_pair { |name, clicked| measures << ((now - clicked) * 1000).round if text.include?(name) && pending.delete(name) }
      sleep 0.2
    end
  end

  def run_load!(tablets, api, env, browsers:, desk:)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    running = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline }
    pending = Concurrent::Map.new
    desk_measures = Concurrent::Array.new
    desk_leaks = Concurrent::Array.new
    threads = tablets.each_with_index.map { |(client, tenant), i| Thread.new { tablet_loop(client, tenant, i, env, running) } }
    threads << Thread.new { api_loop(api, env[:token], running) }
    threads += browsers.each_with_index.map do |(browser, tenant, _), i|
      on_arrival = tenant == env[:acme] ? ->(name, clicked) { pending[name] = clicked } : nil
      Thread.new { browser_loop(browser, i, running, on_arrival) }
    end
    # Le poste attend au plus presence_limit_ms après la fin de la charge pour les dernières arrivées.
    give_up = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline + (presence_limit_ms / 1000.0) + 5 }
    watcher = Thread.new { desk_loop(desk, pending, desk_measures, desk_leaks, -> { !running.call && (threads.none?(&:alive?) || give_up.call) }) }
    threads.each(&:join)
    watcher.join
    { measures: desk_measures.to_a, leaks: desk_leaks.to_a.uniq, missing: pending.keys }
  end

  def browsers_report(browsers, desk_result)
    screens = browsers.flat_map { |b, _, _| b.transitions.map { |t| t["ms"] } }
    arrivals = browsers.flat_map { |b, _, _| b.arrivals.map { |t| t["ms"] } }
    {
      "journeys" => browsers.map { |b, _, _| b.arrivals.size },
      "first_paint_ms" => browsers.map { |b, _, _| b.first_paint_ms&.round }, "screen_transitions" => screens.size,
      "screen_p95_ms" => p95(screens), "screen_median_ms" => screens.sort[screens.size / 2], "screen_max_ms" => screens.max,
      "arrival_p95_ms" => p95(arrivals), "arrival_max_ms" => arrivals.max,
      "errors" => browsers.flat_map { |b, _, _| b.errors }.tally, "leaks" => browsers.flat_map { |b, _, _| b.leaks } + desk_result[:leaks],
      "presence_measures" => desk_result[:measures].size, "presence_p95_ms" => p95(desk_result[:measures]),
      "presence_max_ms" => desk_result[:measures].max, "presence_missing" => desk_result[:missing]
    }
  end

  def report_for(tablets, api, env, exceptions)
    kiosk_samples = tablets.flat_map { |client, _| client.samples }
    {
      "seconds" => seconds, "tablets" => tablets.size, "kiosk_requests" => kiosk_samples.size,
      "kiosk_p95_ms" => p95(kiosk_samples), "kiosk_max_ms" => kiosk_samples.max,
      "api_requests" => api.samples.size, "api_p95_ms" => p95(api.samples), "api_max_ms" => api.samples.max,
      "arrivals" => ActsAsTenant.with_tenant(env[:acme]) { CheckIn.count },
      "errors" => (tablets.flat_map { |c, _| c.errors } + api.errors).tally,
      "leaks" => (tablets.flat_map { |c, _| c.leaks } + api.leaks).uniq,
      "exceptions" => Array.new(exceptions.size) { exceptions.pop }.tally,
      "slowest" => (tablets.flat_map { |c, _| c.trace } + api.trace).max_by(10, &:last)
    }
  end

  # Exceptions des requêtes en erreur (classe et premier appel applicatif), pour le rapport.
  def error_subscriber(exceptions)
    Class.new do
      define_method(:report) do |error, **|
        exceptions << "#{error.class}: #{error.message.first(120)} @ #{error.backtrace&.find { |l| l.include?('/app/') }}"
      end
    end.new
  end

  # Puma comme la configuration livrée (config/puma.rb, .env.example : un processus, RAILS_MAX_THREADS=5 fils), et non
  # les 4 fils par défaut du serveur de Capybara ; réglage gardé pendant tout l'exemple : navigateurs et clients HTTP
  # partagent ce serveur (vérifié par le rapport).
  around do |example|
    previous = Capybara.server
    threads = Integer(ENV.fetch("RAILS_MAX_THREADS", 5)).clamp(1, 5)
    Capybara.server = :puma, { Silent: true, Threads: "#{threads}:#{threads}" }
    example.run
  ensure
    Capybara.server = previous
  end

  def expect_within_limits!(report)
    load, browser = report.values_at("http", "browsers")
    expect([ load["errors"], load["leaks"], browser["errors"], browser["leaks"], browser["presence_missing"] ]).to eq([ {}, [], {}, [], [] ])
    expect(browser["journeys"]).to all(be_positive)
    expect([ load["kiosk_p95_ms"], load["api_p95_ms"] ]).to all(be < limit_ms)
    expect(browser["screen_p95_ms"]).to be < screen_limit_ms
    expect(browser["first_paint_ms"]).to all(be < paint_limit_ms)
    expect(browser["presence_max_ms"]).to be < presence_limit_ms
  end

  it "tient 16 tablettes, 4 iPad, l'API et le poste d'accueil sans erreur ni fuite, dans les seuils du CDC" do
    env = install!
    exceptions = Queue.new
    subscriber = error_subscriber(exceptions)
    Rails.error.subscribe(subscriber)
    browsers = start_browsers!(env)
    desk = start_desk!
    server = browsers.first.last.server
    base = "http://#{server.host}:#{server.port}"
    tablets = activate_tablets!(env, base)
    api = PerfTabletClient.new(base, [ env[:globex].name, env[:globex].public_id ])
    warm_up!(tablets, api, env)
    ActiveRecord::Base.connection_pool.release_connection # le fil du test ne garde pas une connexion pendant la charge
    desk_result = run_load!(tablets, api, env, browsers: browsers, desk: desk)
    ports = (browsers.map { |_, _, s| s.server.port } + [ desk.server.port ]).uniq
    report = { "http" => report_for(tablets, api, env, exceptions), "browsers" => browsers_report(browsers, desk_result),
               "server_ports" => ports }
    Rails.error.unsubscribe(subscriber)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette"))
    File.write(Rails.root.join("tmp/recette/perf_load.json"), JSON.pretty_generate(report))
    expect(ports).to eq([ server.port ])
    expect_within_limits!(report)
  ensure
    (Array(browsers).map(&:last) + [ desk ]).compact.each(&:quit)
  end
end
