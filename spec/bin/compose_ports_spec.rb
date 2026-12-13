# frozen_string_literal: true

require "rails_helper"
require "yaml"

# Exigences couvertes : SECU-10 (revue secu_ports_publies du 14/11/2026)
# Garde : aucun port de compose.yaml n'est publié sans adresse d'écoute (Docker écouterait sur 0.0.0.0 et [::], souvent
# avant les règles du pare-feu, sur un hôte qui sert aussi la production). Tout port écoute sur SEUIL_BIND_ADDRESS
# (défaut 127.0.0.1) ; Caddy du profil tls (recette sur iPad réel) a son adresse, SEUIL_TLS_BIND_ADDRESS, boucle locale
# par défaut aussi (LOW de la revue : jamais tout le réseau sans le demander).
# Lecture du fichier et résolution des valeurs par défaut comme le fait « docker compose config » (la CI tourne dans
# un conteneur, sans Docker).
RSpec.describe "compose.yaml : ports publiés sur la boucle locale", type: :task do
  let(:bind) { "${SEUIL_BIND_ADDRESS:-127.0.0.1}:" }
  let(:tls_bind) { "${SEUIL_TLS_BIND_ADDRESS:-127.0.0.1}:" }

  def compose(path = "compose.yaml") = YAML.safe_load(Rails.root.join(path).read, aliases: true)

  def published(path = "compose.yaml")
    compose(path).fetch("services").flat_map do |name, service|
      Array(service["ports"]).map { |port| [ name, Array(service["profiles"]), port ] }
    end
  end

  # « ${VAR:-défaut} » → défaut (variable absente, comme en CI et après bin/setup), puis l'adresse d'écoute.
  def host_ip(port)
    resolved = port.to_s.gsub(/\$\{(\w+):-([^}]*)\}/) { ENV.fetch(Regexp.last_match(1), nil).presence || Regexp.last_match(2) }
    parts = resolved.split(":")
    parts.size == 3 ? parts.first : nil # « hôte:conteneur » seul = toutes les adresses
  end

  it "chaque port a une adresse d'écoute, la boucle locale par défaut, Caddy (profil tls) compris" do
    ports = published
    expect(ports.size).to be >= 10
    ports.each do |name, profiles, port|
      if name == "caddy"
        expect([ profiles, port, host_ip(port) ]).to match([ [ "tls" ], start_with(tls_bind), "127.0.0.1" ])
      else
        expect(port).to start_with(bind), "#{name} : #{port}"
        expect(host_ip(port)).to eq("127.0.0.1"), "#{name} : #{port}"
      end
    end
  end

  it "le défaut sûr n'est jamais remplacé par bin/setup (.env.example ne fixe pas SEUIL_BIND_ADDRESS)" do
    env = Rails.root.join(".env.example").read
    expect(env).not_to match(/^\s*SEUIL_BIND_ADDRESS=/)
    expect(Rails.root.join("bin/setup").read).not_to include("SEUIL_BIND_ADDRESS")
  end

  # Installation par l'assistant (points 21-22) : même défaut sûr ; le reverse proxy TLS du même hôte s'y branche.
  it "compose.community.yaml publie seulement le port web, sur la boucle locale par défaut" do
    ports = published("compose.community.yaml")
    expect(ports.map(&:first)).to eq([ "web" ])
    expect([ ports.first.last, host_ip(ports.first.last) ]).to eq([ "${SEUIL_BIND_ADDRESS:-127.0.0.1}:${SEUIL_HTTP_PORT:-8080}:8080", "127.0.0.1" ])
  end

  # ADR-0006, arbitrage Axionyx du 09/12 19:25Z puis 19:26Z : web et jobs ne tiennent que le DML (seuil_config en
  # lecture seule, jamais seuil_migration) ; une seule commande qui rend la main (seul config est attendu).
  it "compose.community.yaml : seuil_migration jamais dans web ni jobs, et aucune attente d'installer ni de migrate" do
    services = compose("compose.community.yaml").fetch("services")
    volumes = services.transform_values { |service| Array(service["volumes"]).map(&:to_s) }
    %w[web jobs].each do |name|
      expect(volumes[name].grep(/seuil_migration/)).to eq([]), name
      expect(volumes[name]).to include("seuil_config:/config:ro")
      expect(services[name]["environment"].to_h.keys.grep(/ADMIN_PASSWORD|ROOT_PASSWORD|MIGRATION_FILE/)).to eq([]), name
    end
    %w[installer migrate config].each { |name| expect(volumes[name]).to include("seuil_migration:/migration"), name }
    services.each do |name, service|
      expect(service["depends_on"].to_h.keys - [ "config" ]).to eq([]), name
    end
  end

  it "la garde attrape un port sans adresse ou sur 0.0.0.0" do
    expect(host_ip("${SEUIL_WEB_PORT:-3400}:3400")).to be_nil
    expect(host_ip("0.0.0.0:3400:3400")).to eq("0.0.0.0")
    expect(host_ip("#{bind}${SEUIL_WEB_PORT:-3400}:3400")).to eq("127.0.0.1")
  end
end
