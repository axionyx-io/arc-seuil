# frozen_string_literal: true

require "spec_helper"
require "yaml"
require "socket"
require "rack/test"
require "tmpdir"
require_relative "../../../../lib/seuil/installer/gate"

# Exigences couvertes : V2-21, V2-22 (une seule commande : web tient le port publié et relaie vers l'assistant, service
# interne, tant que le schéma n'est pas à jour ; arbitrage Axionyx du 09/12 19:26Z, conditions G5 de 19:37Z (a)-(c)).
RSpec.describe Seuil::Installer::Gate do
  include Rack::Test::Methods

  # Assistant factice sur un port libre : rend la méthode, le chemin, l'hôte, le cookie et le corps reçus.
  let(:upstream_app) do
    lambda do |env|
      request = Rack::Request.new(env)
      body = "#{request.request_method} #{request.fullpath} host=#{env['HTTP_HOST']} cookie=#{request.cookies['seuil_install']} " \
             "proto=#{env['HTTP_X_FORWARDED_PROTO']} xff=#{env['HTTP_X_FORWARDED_FOR']} body=#{request.body.read}"
      [ 303, { "location" => "/install/database", "set-cookie" => "seuil_install=abc; path=/install; httponly",
               "content-security-policy" => "default-src 'none'" }, [ body ] ]
    end
  end
  let(:port) { TCPServer.open("127.0.0.1", 0).then { |s| s.addr[1].tap { s.close } } }
  let(:app) { described_class.new(timeout: 5) }

  before do
    stub_const("Seuil::Installer::Gate::UPSTREAM", URI("http://127.0.0.1:#{port}"))
    stub_const("Seuil::Http::INTERNAL_TARGETS", [ [ "127.0.0.1", port ] ])
    allow(Seuil::Http).to receive(:rails_process?).and_return(false) # la porte tourne sans Rails
  end

  def with_upstream
    server = Puma::Server.new(upstream_app, nil, min_threads: 1, max_threads: 2, log_writer: Puma::LogWriter.null)
    server.add_tcp_listener("127.0.0.1", port)
    server.run
    yield
  ensure
    server&.stop(true)
  end

  it "relaie /install/* : méthode, chemin, cookie et proto ; jamais Host ni X-Forwarded-For du client" do
    with_upstream do
      set_cookie "seuil_install=sid42"
      header "X-Forwarded-Proto", "https"
      header "X-Forwarded-For", "203.0.113.7"
      header "Host", "evil.example"
      post "/install/token?lang=de", "token=t&csrf=c"
      expect(last_response.status).to eq(303)
      expect(last_response.body).to eq("POST /install/token?lang=de host=127.0.0.1:#{port} cookie=sid42 proto=https xff= body=token=t&csrf=c")
      expect(last_response.headers).to include("location" => "/install/database", "content-security-policy" => "default-src 'none'")
      expect(Array(last_response.headers["set-cookie"]).join).to include("seuil_install=abc")
    end
  end

  it "ne relaie rien hors de /install/*, ni méthode autre que GET, HEAD, POST, ni corps de plus de 64 Kio" do
    with_upstream do
      get "/"
      expect([ last_response.status, last_response.headers["location"] ]).to eq([ 303, "/install" ])
      # Revue de code i-m5 : tout autre chemin → redirection vers /install servie par la porte, rien relayé.
      %w[/app /api/v1/visits /installer /install/../app /install/./token /up/jobs /install%2F..%2Fapp].each do |path|
        get path
        expect([ last_response.status, last_response.headers["location"] ]).to eq([ 303, "/install" ]), path
      end
      put "/install/token", "x"
      expect(last_response.status).to eq(405)
      # Revue de code D1 : un verbe venu de l'extérieur ne désigne jamais une classe Ruby (File, Logger, Kernel…).
      Dir.mktmpdir do |dir|
        target = File.join(dir, "cree-par-un-verbe")
        %w[FILE LOGGER KERNEL DIR IO PROCESS].each do |verb|
          request("/install/#{File.basename(target)}", method: verb)
          expect(last_response.status).to eq(405), verb
        end
        expect(File.exist?(target)).to be(false)
      end
      post "/install/token", "a" * (64 * 1024 + 1) # revue de code i-m4 : jamais tronqué
      expect(last_response.status).to eq(413)
    end
  end

  it "sans assistant joignable (installation finie, migrations en cours) : page « Arc Seuil démarre », 503" do
    get "/install"
    expect([ last_response.status, last_response.body ]).to match([ 503, include("Arc Seuil démarre") ])
  end

  # Axionyx 10/12 06h26 : « Ouvrir Arc Seuil » (GET de l'adresse /app) cliqué avant la fin des migrations : la page
  # d'attente, rechargée seule, jamais un 303 vers l'assistant qui remontrerait la page des codes.
  it "installation finie (marqueur installed) : toute adresse hors /install reçoit la page « Arc Seuil démarre » (503)" do
    finished = described_class.new(timeout: 5, installed: -> { true })
    statuses = %w[/app /app? / /api/v1/visits].map do |path|
      response = Rack::MockRequest.new(finished).get(path)
      [ response.status, response.headers["location"], response.body.include?("Arc Seuil démarre"), response.body.include?('http-equiv="refresh"') ]
    end
    expect(statuses).to all(eq([ 503, nil, true, true ]))
    expect(Rack::MockRequest.new(finished).get("/install").status).to eq(503) # assistant arrêté : même page, sans relais
  end

  # Axionyx 10/12 07h31 (mineur revue de code (b)) : la page d'attente parle la langue choisie à l'installation (notée dans le
  # marqueur), sinon celle du navigateur parmi FR, DE, EN, sinon le français.
  def starting_page(marker_lang, accept)
    gate = described_class.new(timeout: 5, installed: -> { true }, installed_lang: -> { marker_lang })
    response = Rack::MockRequest.new(gate).get("/app", "HTTP_ACCEPT_LANGUAGE" => accept)
    [ response.status, response.body[/lang="(\w+)"/, 1], response.body[%r{<h1>(.*)</h1>}, 1], response.headers["vary"] ]
  end

  it "page « démarre » dans la langue de l'installation, quel que soit Accept-Language" do
    expect(starting_page("de", "en-US,en;q=0.9")).to eq([ 503, "de", "Arc Seuil startet…", "Accept-Language" ])
    expect(starting_page("en", nil)).to eq([ 503, "en", "Arc Seuil is starting…", "Accept-Language" ])
    expect(starting_page("fr", "de")).to eq([ 503, "fr", "Arc Seuil démarre…", "Accept-Language" ])
    expect(described_class::STARTING.values).to all(include('http-equiv="refresh" content="5; url=/"', "logs installer migrate web"))
  end

  it "page « démarre » sans langue d'installation : Accept-Language (FR, DE, EN, poids, q=0 refusée), repli FR" do
    expect(starting_page(nil, "de-CH,de;q=0.9,en;q=0.8")).to eq([ 503, "de", "Arc Seuil startet…", "Accept-Language" ])
    expect(starting_page("xx", "it-CH, it;q=0.9, en;q=0.5").first(3)).to eq([ 503, "en", "Arc Seuil is starting…" ])
    expect(starting_page(nil, "it").first(3)).to eq([ 503, "fr", "Arc Seuil démarre…" ])
    expect(starting_page(nil, nil).first(3)).to eq([ 503, "fr", "Arc Seuil démarre…" ])
    expect(starting_page(nil, "en;q=0.2, de;q=0.8").first(2)).to eq([ 503, "de" ])
    expect(starting_page(nil, "de;q=0, en").first(2)).to eq([ 503, "en" ]) # q=0 : refusée
  end

  # Axionyx 10/12 07h36 : un marqueur posé avant cette version (heure seule) ou altéré ne casse rien ; la langue sort
  # d'une liste fermée, jamais recopiée du fichier.
  it "lit la langue du marqueur : nouveau format seulement, ancien format ou valeur hors liste → Accept-Language" do
    Dir.mktmpdir do |dir|
      marker = File.join(dir, "installed")
      lang_of = lambda do |content|
        content ? File.write(marker, content) : FileUtils.rm_f(marker)
        described_class.marker_lang(marker)
      end
      expect([ "2026-12-10T06:30:00Z de\n", "2026-12-10T06:30:00Z en\n", "2026-12-10T06:30:00Z\n", "2026-12-10T06:30:00Z xx\n",
               "2026-12-10T06:30:00Z <script>\n", "", nil ].map(&lang_of)).to eq([ "de", "en", nil, nil, nil, nil, nil ])
      expect(described_class.marker_lang(marker)).to be_nil # absent
      File.write(marker, "2026-12-10T06:30:00Z\n") # installation faite avant la mise à jour
      gate = described_class.new(timeout: 5, installed: -> { File.exist?(marker) }, installed_lang: -> { described_class.marker_lang(marker) })
      page = ->(accept) { Rack::MockRequest.new(gate).get("/app", "HTTP_ACCEPT_LANGUAGE" => accept).then { |r| [ r.status, r.body[/lang="(\w+)"/, 1], r.headers["vary"] ] } }
      expect([ page.call("de-CH"), page.call(nil) ]).to eq([ [ 503, "de", "Accept-Language" ], [ 503, "fr", "Accept-Language" ] ])
      File.write(marker, "2026-12-10T06:30:00Z de\n") # marqueur du nouveau format : sa langue l'emporte
      expect([ page.call("en"), page.call(nil) ]).to eq([ [ 503, "de", "Accept-Language" ], [ 503, "de", "Accept-Language" ] ])
      File.write(marker, "2026-12-10T06:30:00Z xx\n")
      expect(page.call(nil)).to eq([ 503, "fr", "Accept-Language" ])
    end
  end

  # Axionyx 10/12 07h57 : Thruster tient :8080 et sert, pendant le démarrage de Rails, la page écrite par
  # « gate.rb --starting-page » (BAD_GATEWAY_PAGE). Axionyx 06:58Z : constantes de langue seules, aucune valeur lue.
  it "écrit la page 502 de Thruster par le vrai chemin : langue du marqueur, sinon les trois, jamais une valeur lue" do
    Dir.mktmpdir do |dir|
      page = File.join(dir, "seuil-starting.html")
      write = lambda do |marker|
        marker ? File.write(File.join(dir, "installed"), marker) : FileUtils.rm_f(File.join(dir, "installed"))
        system({ "SEUIL_CONFIG_DIR" => dir }, RbConfig.ruby, File.expand_path("../../../../lib/seuil/installer/gate.rb", __dir__),
               "--starting-page", page, exception: true)
        File.read(page)
      end
      expect(write.call("2026-12-10T06:30:00Z de\n")).to eq(described_class::STARTING.fetch("de"))
      expect(write.call(nil)).to eq(described_class::STARTING_ALL) # première installation : langue pas encore choisie
      expect(write.call("2026-12-10T06:30:00Z\n")).to eq(described_class::STARTING_ALL) # ancien format
      expect(write.call("2026-12-10T06:30:00Z <script>x</script> #{dir}\n")).to eq(described_class::STARTING_ALL)
      expect(described_class::STARTING_ALL).to include("Arc Seuil démarre…", "Arc Seuil startet…", "Arc Seuil is starting…",
                                                       'http-equiv="refresh" content="5; url=/"')
      expect([ Dir.children(dir).sort, File.read(page).include?(dir) ]).to eq([ %w[installed seuil-starting.html], false ])
    end
  end

  # Axionyx 08h29 (3) : tant que la page des codes n'a pas été rendue, la page « démarre » de la PORTE le dit, avec le
  # lien constant /install/done ; condition relue à chaque requête (jamais figée), absente une fois les codes affichés.
  it "page « démarre » : ligne « informations pas encore affichées » avant codes-shown, absente après (FR, DE, EN)" do
    shown = false
    gate = described_class.new(timeout: 5, installed: -> { true }, installed_lang: -> { nil }, codes_pending: -> { !shown })
    page = ->(lang) { Rack::MockRequest.new(gate).get("/app", "HTTP_ACCEPT_LANGUAGE" => lang).body }
    before = %w[fr de en].map { |lang| page.call(lang) }
    expect(before.map { |body| body.scan(%r{<a href="([^"]*)">}).flatten }).to all(eq([ "/install/done" ]))
    expect(before).to eq(described_class::STARTING_PENDING.values_at("fr", "de", "en"))
    expect(before.zip(described_class::PENDING_TEXT.values_at("fr", "de", "en"))).to all(satisfy { |body, text| body.include?(text) })
    shown = true
    expect(%w[fr de en].map { |lang| page.call(lang) }).to eq(described_class::STARTING.values_at("fr", "de", "en"))
    expect(described_class::STARTING_ALL).not_to include("/install/done") # page 502 de Thruster : jamais la ligne
  end

  # Axionyx 10h31-10h32, revue de code 09h31 point B : la ligne présume l'assistant vivant (lien + secours) ; quand la porte SAIT
  # l'assistant injoignable (relais refusé), elle sert la page sans lien, avec done.expired (même texte que l'assistant).
  it "codes en attente : ligne avec lien et secours ; assistant injoignable : page sans lien, « plus disponibles » (FR, DE, EN)" do
    gate = described_class.new(timeout: 5, installed: -> { true }, installed_lang: -> { nil }, codes_pending: -> { true })
    locales = YAML.safe_load_file(File.expand_path("../../../../lib/seuil/installer/locales.yml", __dir__))
    langs = %w[fr de en]
    alive = langs.map { |lang| Rack::MockRequest.new(gate).get("/app", "HTTP_ACCEPT_LANGUAGE" => lang).body }
    dead = langs.map { |lang| Rack::MockRequest.new(gate).get("/install/done", "HTTP_ACCEPT_LANGUAGE" => lang) }
    expect(alive.zip(described_class::PENDING_AFTER.values_at(*langs))).to all(satisfy { |body, after| body.include?(after) })
    expect(alive.first).to include("ouvrez <a href=\"/install/done\">/install/done</a> (si cette page ne répond pas, créez un " \
                                   "accès de secours avec seuil:rescue_account).")
    expect(dead.map(&:status)).to all(eq(503))
    expect(dead.map(&:body)).to eq(described_class::STARTING_EXPIRED.values_at(*langs))
    expect(dead.map(&:body).zip(langs)).to all(satisfy { |body, lang| body.include?(locales[lang]["done"]["expired"]) && !body.include?("<a ") })
  end

  # revue de code 09h35 : repli égal au texte de l'assistant (aucune dérive) ; un à-coup (délai, connexion coupée) garde le lien.
  it "texte « plus disponibles » : repli identique à locales.yml ; délai ou connexion coupée : lien gardé, pas « plus disponibles »" do
    expect(described_class::EXPIRED_TEXT).to eq(described_class::EXPIRED_FALLBACK)
    Dir.mktmpdir do |dir|
      broken = { "absent" => nil, "illisible" => "fr: [\n", "sans clé" => "fr:\n  done: {}\n", "vide" => "" }.map do |name, body|
        path = File.join(dir, "#{name}.yml")
        File.write(path, body) if body
        described_class.expired_text(path)
      end
      expect(broken).to all(eq(described_class::EXPIRED_FALLBACK))
    end
    gate = described_class.new(timeout: 5, installed: -> { true }, installed_lang: -> { "fr" }, codes_pending: -> { true })
    alive = described_class::STARTING_PENDING.fetch("fr")
    dead = described_class::STARTING_EXPIRED.fetch("fr")
    alive_errors = [ Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, IOError, EOFError, Errno::ECONNRESET, Errno::EPIPE,
                     Errno::ETIMEDOUT, Errno::ECONNABORTED, Errno::ENOTCONN, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError,
                     Zlib::DataError, Zlib::BufError ]
    dead_errors = [ Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ENETUNREACH, SocketError ]
    pages = (alive_errors + dead_errors).to_h do |error|
      allow(Seuil::Http).to receive(:start).and_raise(error)
      response = Rack::MockRequest.new(gate).get("/install/done")
      [ error, [ response.status, response.body ] ]
    end
    expect(pages).to eq(alive_errors.to_h { |e| [ e, [ 503, alive ] ] }.merge(dead_errors.to_h { |e| [ e, [ 503, dead ] ] }))
    allow(Seuil::Http).to receive(:start).and_raise(ArgumentError) # erreur de programmation : non rattrapée
    expect { Rack::MockRequest.new(gate).get("/install/done") }.to raise_error(ArgumentError)
  end

  it "sans assistant joignable, la page « démarre » suit aussi Accept-Language" do
    header "Accept-Language", "en-GB,en;q=0.9"
    get "/install"
    expect([ last_response.status, last_response.body ]).to match([ 503, include("Arc Seuil is starting…", 'lang="en"') ])
  end

  # Revue de code i-m7 : pendant l'installation, le conteneur web reste « healthy » (la porte répond).
  # G5 FINAL : Permissions-Policy, toutes fonctions refusées, sur CHAQUE réponse propre de la porte (les
  # réponses relayées portent celle de l'assistant, spec d'app_spec) ; pas de HSTS.
  it "Permissions-Policy (tout refusé) sur chaque réponse propre de la porte ; jamais de HSTS" do
    policy = Seuil::Installer::Headers::PERMISSIONS_POLICY
    responses = [ -> { get "/up" }, -> { get "/" }, -> { put "/install" }, -> { post "/install/token", "x" * (65 * 1024) },
                  -> { get "/install" } ] # assistant injoignable : page « démarre »
    seen = responses.map do |call|
      call.call
      [ last_response.status, last_response.headers["permissions-policy"], last_response.headers.key?("strict-transport-security") ]
    end
    expect(seen.map(&:first)).to eq([ 200, 303, 405, 413, 503 ])
    expect(seen.map { |_, header, hsts| [ header, hsts ] }).to all(eq([ policy, false ]))
    expect(policy.split(", ")).to include("camera=()", "microphone=()", "geolocation=()", "payment=()", "usb=()", "fullscreen=()")
    expect(policy.split(", ")).to all(match(/\A[a-z-]+=\(\)\z/)) # aucune origine autorisée, pas même self
  end

  it "répond 200 « installation en cours » sur /up, sans rien relayer" do
    get "/up"
    expect([ last_response.status, last_response.body ]).to eq([ 200, "installation en cours\n" ])
  end

  # Axionyx 10/12 15h52, revue de code 14h52 (1)-(6) : /up passe à 503 si l'installation reste bloquée plus de N minutes APRÈS la
  # remise des codes (handed_over?) ; N compté depuis le PREMIER instant de cet état, horloge monotone injectée.
  describe "/up : installation bloquée (SEUIL_GATE_UNHEALTHY_AFTER)" do
    let(:now) { [ 1000.0 ] }
    let(:state) { { installed: true, codes_pending: false } }
    let(:app) do
      described_class.new(timeout: 5, installed: -> { state[:installed] }, codes_pending: -> { state[:codes_pending] },
                          unhealthy_after: 15, clock: -> { now.first })
    end

    def up_at(minutes)
      now[0] = 1000.0 + (minutes * 60)
      get "/up"
      [ last_response.status, last_response.body ]
    end

    it "installation absente : 200 « installation en cours », quelle que soit la durée" do
      state[:installed] = false
      expect([ up_at(0), up_at(16), up_at(600) ]).to all(eq([ 200, "installation en cours\n" ]))
    end

    it "codes pas encore remis (attente volontaire) : 200 à 14 puis 16 min ; le compte ne commence qu'à la remise" do
      state[:codes_pending] = true
      expect([ up_at(0), up_at(14), up_at(16) ]).to all(eq([ 200, "installation en cours\n" ]))
      state[:codes_pending] = false # codes remis à 16 min : le compte part de là
      expect([ up_at(16), up_at(31), up_at(32) ].map(&:first)).to eq([ 200, 200, 503 ]) # 15 min pile : encore 200
    end

    it "codes remis et non prête : 200 jusqu'à N, 503 au-delà, corps explicite sans secret" do
      expect(up_at(0).first).to eq(200)
      expect(up_at(15).first).to eq(200)
      status, body = up_at(16)
      expect(status).to eq(503)
      expect(body).to include("n'a toujours pas démarré depuis plus de 15 min", "startet aber seit mehr als 15 Min. nicht",
                              "has not started for more than 15 min",
                              "docker compose -f compose.community.yaml logs migrate web jobs")
    end

    it "le compte repart de zéro si la porte sort de l'état bloqué" do
      up_at(0)
      expect(up_at(16).first).to eq(503)
      state[:installed] = false
      expect(up_at(17).first).to eq(200)
      state[:installed] = true
      expect([ up_at(18).first, up_at(33).first, up_at(34).first ]).to eq([ 200, 200, 503 ])
    end

    it "le 503 porte les en-têtes de la porte (no-store, X-Frame-Options, CSP, Permissions-Policy), pas de HSTS" do
      up_at(0)
      up_at(16)
      expect(last_response.status).to eq(503)
      expect(last_response.headers.slice("content-type", "cache-control", "x-frame-options", "content-security-policy",
                                         "permissions-policy")).to eq(
        "content-type" => "text/plain", "cache-control" => "no-store", "x-frame-options" => "DENY",
        "content-security-policy" => "default-src 'none'; frame-ancestors 'none'",
        "permissions-policy" => Seuil::Installer::Headers::PERMISSIONS_POLICY)
      expect(last_response.headers).not_to have_key("strict-transport-security")
    end

    it "horloge par défaut : monotone (CLOCK_MONOTONIC), pas l'heure murale" do
      allow(Process).to receive(:clock_gettime).and_call_original
      described_class.new(installed: -> { true }).call(Rack::MockRequest.env_for("/up"))
      expect(Process).to have_received(:clock_gettime).with(Process::CLOCK_MONOTONIC)
    end
  end

  it "SEUIL_GATE_UNHEALTHY_AFTER arrive dans le conteneur web (défaut 15), avec l'environnement commun" do
    compose = YAML.safe_load_file(File.expand_path("../../../../compose.community.yaml", __dir__), aliases: true)
    env = compose.dig("services", "web", "environment")
    expect(env).to include("SEUIL_GATE_UNHEALTHY_AFTER" => "${SEUIL_GATE_UNHEALTHY_AFTER:-15}")
    expect(env).to include(compose.fetch("x-env"))
  end

  describe ".unhealthy_after_minutes (SEUIL_GATE_UNHEALTHY_AFTER, minutes, plafond 1440)" do
    it "entier de 1 à 1440 gardé ; vide, absent, 0, négatif, non numérique ou au-delà de 1440 → 15" do
      expect(%w[1 60 15 1440].map { |v| described_class.unhealthy_after_minutes(v) }).to eq([ 1, 60, 15, 1440 ])
      expect([ nil, "", " ", "0", "-5", "abc", "1.5", "0x10", "15min", "1441", "99999999999" ].map { |v| described_class.unhealthy_after_minutes(v) })
        .to all(eq(15))
    end
  end

  it "ne joint jamais une autre cible que la liste fermée (mode :internal)" do
    stub_const("Seuil::Http::INTERNAL_TARGETS", [ [ "installer", 8080 ] ])
    expect { get "/install" }.to raise_error(Seuil::Http::Refused)
  end
end
