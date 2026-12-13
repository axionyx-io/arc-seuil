# frozen_string_literal: true

require "rails_helper"
require "rack/test"
require "tmpdir"
require "socket"
require "cgi"
require_relative "../../../../lib/seuil/installer/app"

# Exigences couvertes : V2-21, V2-22 (écran 2 de l'assistant). Lot du 11/12, item 9 (décision 4 du rapport du 10/12) :
# les causes CONNUES d'un échec de connexion sont traduites en messages fixes FR/DE/EN, par numéro d'erreur MySQL (et
# code système pour 2002/2003) ; jamais le texte du serveur ; cause inconnue → message générique seul. Codes mesurés le
# 11/12 avec le client de l'image (MariaDB Connector/C 3.3.20) : port fermé 2002 « (115) », délai 2002 « (110) », hôte
# inconnu 2005. Accès refusé (denied_*), TLS refusé (tls) et TLS exigé (insecure) gardent leur message de statut.
RSpec.describe Seuil::Installer::DatabaseCheck do
  include Rack::Test::Methods

  let(:base) do
    { host: ENV.fetch("DB_HOST", "127.0.0.1"), port: ENV.fetch("DB_PORT", "3306"), name: "seuil_cause_#{SecureRandom.hex(3)}",
      app_user: "u", app_password: "p" * 40, admin_user: "a", admin_password: "q" * 40 }
  end
  # Message du serveur volontairement « bavard » (hôte interne, compte) : il ne doit jamais paraître à l'écran.
  let(:raw) { "Can't connect to server on 'db-interne.acme.example' as 'seuil_admin'" }
  let(:sockets) { [] } # serveur local muet et sa file d'attente (silent_port)

  after { sockets.each(&:close) }

  def fake(code, message)
    error = Class.new(StandardError) { define_method(:error_number) { code } }
    Class.new { define_singleton_method(:new) { |**| raise error, message } }
  end

  def verdict(code, message = raw, probe: ->(*) { flunk "sonde inattendue" }) = described_class.new(base, client_class: fake(code, message), probe: probe).call

  it "classe chaque cause connue par son code et son code système" do
    expect(verdict(2005, "Unknown server host 'x' (-2)").cause_key).to eq("unknown_host")
    expect(verdict(2003, "#{raw} (111)").cause_key).to eq("refused")
    expect([ verdict(2002, "#{raw} (101)"), verdict(2002, "#{raw} (113)") ].map(&:cause_key)).to eq(%w[network network])
    expect(verdict(2002, "#{raw} (110)").cause_key).to eq("timeout")
    expect(verdict(1049).cause_key).to eq("unknown_database")
  end

  it "lit la cause d'un 115 par la sonde TCP, et le délai d'un serveur muet (2013) ou d'une exception sans numéro" do
    # 115 (EINPROGRESS) : TOUT échec asynchrone ; la cause est celle de la sonde TCP, même hôte et port.
    seen = []
    probe = ->(host, port, timeout) { (seen << [ host, port, timeout ]) && "network" }
    expect(verdict(2002, "#{raw} (115)", probe: probe).cause_key).to eq("network")
    expect(seen).to eq([ [ base[:host], base[:port].to_i, 5 ] ])
    expect(%w[refused network timeout].map { |cause| verdict(2002, "#{raw} (115)", probe: ->(*) { cause }).cause_key })
      .to eq(%w[refused network timeout])
    expect(verdict(2002, "#{raw} (115)", probe: ->(*) { nil }).cause_key).to be_nil # sonde indéterminée : générique
    # 2013, « system error: 110 » : serveur muet (revue de code 06h10, mineur).
    expect(verdict(2013, "Lost connection to server at 'handshake: reading initial communication packet', system error: 110").cause_key)
      .to eq("timeout")
    timeout_error = Class.new(StandardError) { def self.name = "Mysql2::Error::ConnectTimeoutError" }
    expect(described_class.new(base, client_class: Class.new { define_singleton_method(:new) { |**| raise timeout_error } }).call.cause_key)
      .to eq("timeout")
  end

  it "ne donne aucune cause pour un code inconnu ou une cause déjà dite par le statut, et garde les réessais" do
    # Inconnues : générique (2013, 2006, code inconnu, 2002 sans code système, exception sans numéro).
    expect([ verdict(2013), verdict(2006), verdict(9999), verdict(2002, raw), verdict(0) ].map(&:cause_key)).to all(be_nil)
    expect([ verdict(9999), verdict(2013) ].map(&:status)).to all(eq(:unreachable))
    # Statuts qui sont déjà la cause : aucune cause en plus.
    expect([ verdict(1045), verdict(2026), verdict(3159) ].map { |v| [ v.message_key, v.cause_key ] })
      .to eq([ [ "denied_admin", nil ], [ "tls", nil ], [ "insecure", nil ] ])
    # Le retour en arrière du flux est inchangé : 2002/2003 réessayés, 2005 et 1049 non.
    expect([ verdict(2002, "#{raw} (115)", probe: ->(*) { "refused" }), verdict(2005), verdict(1049) ].map(&:retry?)).to eq([ true, false, false ])
  end

  # Serveur local qui ne répond plus : file d'attente pleine (listen(0) et connexions jamais acceptées), le noyau ignore
  # les SYN suivants → délai, sans dépendre des routes de la machine (Axionyx 07h17 : 10.255.255.1 rendrait
  # ENETUNREACH sur un réseau compose sans route par défaut). Mesuré 3/3 : Errno::ETIMEDOUT à 1,0 s.
  def silent_port
    server = Socket.new(:INET, :STREAM)
    sockets << server
    server.bind(Addrinfo.tcp("127.0.0.1", 0))
    server.listen(0)
    port = server.local_address.ip_port
    3.times do
      client = Socket.new(:INET, :STREAM)
      sockets << client
      client.connect_nonblock(Addrinfo.tcp("127.0.0.1", port), exception: false)
    end
    sleep 0.3 # poignées de main en file
    port
  end

  # Sonde au réel : port fermé, adresse libre du sous-réseau du conteneur (aucune machine : ARP sans réponse →
  # EHOSTUNREACH, le cas relevé par revue de code), serveur local muet (délai). Témoin : le vrai MySQL répond.
  it "sonde au réel : port fermé = refusée, hôte absent du réseau = réseau, serveur muet = délai, MySQL ouvert = rien" do
    check = described_class.new(base)
    own = Socket.ip_address_list.find { |address| address.ipv4? && !address.ipv4_loopback? }.ip_address
    expect(check.send(:probe_cause, base[:host], 1, 2)).to eq("refused")
    expect(check.send(:probe_cause, own.sub(/\d+\z/, "250"), 3306, 5)).to eq("network")
    expect(check.send(:probe_cause, "127.0.0.1", silent_port, 1)).to eq("timeout")
    expect(check.send(:probe_cause, base[:host], base[:port].to_i, 2)).to be_nil
  end

  it "mesure au réel : port fermé = connexion refusée, hôte absent du réseau = réseau, nom qui ne se résout pas = hôte inconnu" do
    expect(described_class.new(base.merge(port: "1"), timeout: 2).call.to_h.slice(:status, :cause)).to eq(status: :unreachable, cause: "refused")
    own = Socket.ip_address_list.find { |address| address.ipv4? && !address.ipv4_loopback? }.ip_address
    expect(described_class.new(base.merge(host: own.sub(/\d+\z/, "250"), port: "3306"), timeout: 5).call.to_h.slice(:status, :cause))
      .to eq(status: :unreachable, cause: "network")
    expect(described_class.new(base.merge(host: "absent.invalid"), timeout: 2).call.to_h.slice(:status, :cause))
      .to eq(status: :unreachable, cause: "unknown_host")
  end

  it "liste fermée des causes = exactement les clés database.cause.* en FR, DE et EN" do
    locales = YAML.load_file(Rails.root.join("lib/seuil/installer/locales.yml"))
    expect(%w[fr de en].map { |lang| locales.dig(lang, "database", "cause").keys.sort }).to all(eq(described_class::CAUSE_KEYS.sort))
  end

  describe "écran 2 et page de suivi" do
    let(:store) do
      Seuil::Installer::ConfigStore.new(File.join(Dir.mktmpdir, "config"), migration_dir: File.join(Dir.mktmpdir, "migration"))
    end
    let(:now) { [ Time.utc(2026, 12, 11, 9) ] }
    let(:script) { [] }
    let(:check_class) do
      script = self.script
      Class.new do
        define_method(:initialize) { |_settings, timeout: 5| @timeout = timeout }
        define_method(:call) { script.shift || Seuil::Installer::DatabaseCheck::Result.new(status: :ok) }
      end
    end
    let(:installer) { Seuil::Installer::App.new(store: store, token: "t" * 64, check_class: check_class, clock: -> { now.first }) }
    let(:result) { Seuil::Installer::DatabaseCheck::Result }
    let(:messages) { YAML.load_file(Rails.root.join("lib/seuil/installer/locales.yml")) }

    before do
      store.generate!
      allow(installer).to receive(:interrupted?).and_return(false)
    end

    after { FileUtils.remove_entry(File.dirname(store.dir)) }

    def app = installer
    def csrf = last_response.body[/name="csrf" value="(\h{64})"/, 1]
    def text(body) = CGI.unescapeHTML(body)

    def external!(lang)
      clear_cookies # une session neuve par essai (langue choisie à l'entrée)
      get "/install?lang=#{lang}"
      post "/install/token", "token" => "t" * 64, "csrf" => csrf
      follow_redirect! while last_response.redirect?
      token = csrf
      post "/install/database", "mode" => "external", "name" => "seuil_ext", "host" => "db-interne.acme.example", "port" => "3306",
                                "app_user" => "app", "app_password" => "a" * 40, "admin_user" => "adm", "admin_password" => "b" * 40,
                                "tls" => "required", "action" => "test", "csrf" => token
    end

    it "montre la cause connue dans la langue choisie, avec le message générique, jamais le texte du serveur" do
      %w[fr de en].each do |lang|
        { "unknown_host" => 2005, "unknown_database" => 1049 }.each do |cause, code|
          script.push(result.new(status: :unreachable, code: code, cause: cause, detail: "MySQL #{code}"))
          external!(lang)
          body = text(last_response.body)
          expect(last_response.status).to eq(422)
          expect(body).to include(messages.dig(lang, "database", "status", "unreachable"), messages.dig(lang, "database", "cause", cause))
          expect(body).not_to include("MySQL #{code}", "Unknown", "Can't connect")
        end
      end
    end

    it "cause inconnue : le message générique seul" do
      script.push(result.new(status: :unreachable, code: 9999, detail: "MySQL 9999"))
      external!("fr")
      body = text(last_response.body)
      expect(body).to include(messages.dig("fr", "database", "status", "unreachable"))
      expect(body).not_to include("Cause :", "9999")
    end

    it "attente expirée (connexion refusée pendant 30 s) : « toujours pas prêt » ET la dernière cause connue" do
      get "/install"
      post "/install/token", "token" => "t" * 64, "csrf" => csrf
      follow_redirect! while last_response.redirect?
      token = csrf
      refused = -> { result.new(status: :unreachable, code: 2002, cause: "refused", retryable: true) }
      40.times { script.push(refused.call) }
      post "/install/database", "mode" => "bundled", "name" => "seuil_production", "action" => "next", "csrf" => token
      expect(last_response.location).to end_with("/install/database/wait")
      reloads = 0
      loop do # page d'attente rechargée chaque seconde jusqu'au verdict (30 s au plus)
        now[0] += 1
        get "/install/database/wait"
        reloads += 1
        break unless last_response.status == 200 && reloads < 40
      end
      expect(reloads).to eq(30)
      body = text(last_response.body)
      expect(last_response.status).to eq(422)
      expect(body).to include(messages.dig("fr", "database", "status", "not_ready"), messages.dig("fr", "database", "cause", "refused"))
    end

    it "page de suivi : la cause connue du contrôle repris suit le statut" do
      runner = Seuil::Installer::Runner.new(store: store, settings: {}, install: {}, command: ->(*) { true },
                                            check: -> { result.new(status: :unreachable, code: 2002, cause: "timeout") })
      runner.start && runner.join
      expect([ runner.failure_cause, runner.failure_detail ]).to eq([ "unreachable", "timeout" ])
      unknown = Seuil::Installer::Runner.new(store: store, settings: {}, install: {}, command: ->(*) { true },
                                             check: -> { result.new(status: :unreachable, code: 9999) })
      unknown.start && unknown.join
      expect(unknown.failure_detail).to be_nil
    end
  end
end
