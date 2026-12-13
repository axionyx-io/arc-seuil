# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-08 (webhooks sortants : connexion sur l'adresse vérifiée, jamais par un proxy). Garde de
# toute connexion HTTP sortante (G5 Axionyx du 14/11 10h23, famille de secu_relecture_v0_v2_1311 LOW-5) : chaque appel
# passe par Seuil::Http ; une adresse d'ENTITÉ (webhooks, OIDC) ne passe jamais par le proxy d'environnement ; une
# adresse d'OPÉRATEUR (Exos, UniFi, Microsoft 365, SMS, intranet et Teams) garde le proxy d'entreprise.
RSpec.describe Seuil::Http do
  # Chaque appel de l'application et son mode. Un appel nouveau doit être classé ici (adresse d'entité ou d'opérateur).
  let(:expected_calls) do
    {
      "app/jobs/webhook_delivery_job.rb" => %w[tenant],
      "app/adapters/seuil/adapters/directory/oidc.rb" => %w[tenant],
      "app/adapters/seuil/adapters/access_control/exos.rb" => %w[operator],
      "app/adapters/seuil/adapters/wifi/unifi.rb" => %w[operator],
      # Relais réel des SMS de démonstration par l'API arc-notifications (adresse réglée par l'opérateur, .env).
      "app/jobs/demo_sms_relay_job.rb" => %w[operator],
      "app/adapters/seuil/adapters/messaging/microsoft365.rb" => %w[operator],
      "app/adapters/seuil/adapters/sms/gateway.rb" => %w[operator],
      "app/adapters/seuil/adapters/intranet/webhook.rb" => %w[operator],
      "app/adapters/seuil/adapters/teams/workflow.rb" => %w[operator],
      # Porte de web vers l'assistant (service installer de compose.community.yaml, V2-21).
      "lib/seuil/installer/gate.rb" => %w[internal]
    }
  end

  let(:sources) do
    Dir[Rails.root.join("{app,lib}/**/*.rb")].reject { |path| path == Rails.root.join("lib/seuil/http.rb").to_s }
                                              .to_h { |path| [ Pathname(path).relative_path_from(Rails.root).to_s, File.read(path) ] }
  end

  let(:proxy) { "http://proxy.entreprise.example:3128" }

  def with_environment_proxy(&)
    stub_const("ENV", ENV.to_h.merge(%w[http_proxy https_proxy HTTP_PROXY HTTPS_PROXY].to_h { |name| [ name, proxy ] }))
    yield
  end

  it "refuse tout Net::HTTP nu dans app/ et lib/ : chaque connexion passe par Seuil::Http" do
    bare = sources.select { |_, source| source.match?(/Net::HTTP\s*\.\s*(new|start|get|get_response|post|post_form)\b|URI\.open\b/) }
    expect(bare.keys).to eq([])
  end

  it "met les webhooks et l'OIDC en mode entité, les adaptateurs de l'opérateur en mode opérateur, et rien d'autre" do
    calls = sources.transform_values { |source| source.scan(/Seuil::Http\.(?:start|new)\([^)]*?mode:\s*:(\w+)/m).flatten }.reject { |_, modes| modes.empty? }
    expect(calls).to eq(expected_calls)
  end

  it "en mode entité, ignore le proxy d'environnement et se connecte sur l'adresse vérifiée" do
    with_environment_proxy do
      http = described_class.new(URI("https://hooks.acme.example/seuil"), mode: :tenant, address: "203.0.113.10")
      expect([ http.proxy?, http.ipaddr, http.use_ssl?, http.address ]).to eq([ false, "203.0.113.10", true, "hooks.acme.example" ])
    end
  end

  it "en mode opérateur, garde le proxy d'entreprise, et refuse une adresse vérifiée (réservée au mode entité)" do
    with_environment_proxy do
      http = described_class.new(URI("https://exos.acme.example/api"), mode: :operator)
      expect([ http.proxy?, http.proxy_address, http.proxy_port ]).to eq([ true, "proxy.entreprise.example", 3128 ])
    end
    expect { described_class.new(URI("https://exos.acme.example"), mode: :operator, address: "10.0.0.5") }.to raise_error(ArgumentError)
    expect { described_class.new(URI("https://exos.acme.example"), mode: :entity) }.to raise_error(ArgumentError)
  end

  # V2-21, G5 Axionyx 19:37Z (a) : la porte de web joint l'assistant par le nom du service compose ; liste fermée
  # (hôte et port), jamais de proxy, jamais depuis Rails.
  it "en mode interne : refusé dans un processus Rails, vers une cible hors liste, ou avec une adresse vérifiée" do
    installer = URI("http://installer:8080")
    expect { described_class.new(installer, mode: :internal) }.to raise_error(described_class::Refused, /processus Rails/)
    allow(described_class).to receive(:rails_process?).and_return(false)
    with_environment_proxy do
      http = described_class.new(installer, mode: :internal)
      expect([ http.proxy?, http.address, http.port, http.use_ssl? ]).to eq([ false, "installer", 8080, false ])
    end
    %w[http://installer:3306 http://mysql:8080 https://installer:8080 http://169.254.169.254/].each do |other|
      expect { described_class.new(URI(other), mode: :internal) }.to raise_error(described_class::Refused, /hors liste/), other
    end
    expect { described_class.new(installer, mode: :internal, address: "10.0.0.5") }.to raise_error(ArgumentError)
  end
end
