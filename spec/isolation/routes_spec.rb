# frozen_string_literal: true

require "rails_helper"
require_relative "dataset"

# Point 5 du plan §6 — la preuve de bout en bout : chaque route des quatre espaces est déclarée dans
# routes.yml (sinon échec), puis appelée sous une identité Acme avec les identifiants d'enregistrements
# Globex. Aucune réponse ne doit contenir le canari Globex, un public_id Globex ni le nom « Globex ».
# Le rapport tmp/isolation_report.md récapitule ce qui a été couvert.
RSpec.describe "Isolation — par la route (SECU-04)", :isolation, :roles, type: :request do
  registry = YAML.safe_load_file(Rails.root.join("spec/isolation/routes.yml"), symbolize_names: true).fetch(:routes)

  def application_routes
    Rails.application.routes.routes.filter_map do |r|
      next unless r.defaults[:controller]

      path = r.path.spec.to_s.sub("(.:format)", "")
      next unless path.start_with?("/app", "/api/v1", "/kiosk", "/visit")

      "#{r.verb} #{path}"
    end.uniq
  end

  it "déclare chaque route des quatre espaces dans routes.yml (sinon : route non couverte)" do
    declared = registry.map { |e| e[:route] }
    missing = application_routes - declared
    stale = declared - application_routes
    expect(missing).to eq([]), "routes non couvertes par spec/isolation/routes.yml : #{missing.join(', ')}"
    expect(stale).to eq([]), "routes déclarées mais absentes de l'application : #{stale.join(', ')}"
  end

  describe "appels sous Acme avec les identifiants de Globex" do
    let(:ctx) { IsolationDataset.build(self) }
    let(:acme) { ctx[:acme] }
    let(:globex) { ctx[:globex] }
    let(:globex_kiosk) { create(:kiosk, site: ctx[:sites][globex], name: "Tablette #{ctx[:canary]}") }
    let(:acme_kiosk) { create(:kiosk, site: ctx[:sites][acme], name: "Tablette Acme") }
    let(:globex_markers) do
      ids = ctx[:records].values.map(&:globex).filter_map { |r| r.try(:public_id) }
      ids += [ globex.public_id, ctx[:sites][globex].public_id, globex_kiosk.public_id ]
      ids + [ ctx[:canary], "Globex" ]
    end
    let(:api_token) { with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Isolation", scopes: %w[read]) }.last }
    let(:report) { [] }

    def globex_value(entry)
      model = entry[:model].constantize
      record = model == Kiosk ? globex_kiosk : (model == Tenant ? globex : (model == Site ? ctx[:sites][globex] : ctx[:records].fetch(model).globex))
      record.public_send(entry[:param])
    end

    # Paramètres de chemin imbriqués (ex. :visitor_type_id) : chaîne de méthodes lue sur l'enregistrement
    # Globex de l'entrée (path_params: { visitor_type_id: "visitor_type.public_id" }).
    def nested_path(entry, path)
      (entry[:path_params] || {}).reduce(path) do |result, (name, chain)|
        record = ctx[:records].fetch(entry[:model].constantize).globex
        result.sub(":#{name}", chain.split(".").reduce(record) { |r, m| r.public_send(m) }.to_s)
      end
    end

    def perform(entry)
      verb, path = entry[:route].split(" ", 2)
      path = nested_path(entry, path)
      path = path.sub(/:id\b/, globex_value(entry).to_s) if path.match?(/:id\b/)
      params = (entry[:body] || {}).deep_dup
      if entry[:globex_param]
        # Paramètre imbriqué possible : « visit.site » → params[:visit][:site].
        *parents, leaf = entry[:globex_param].to_s.split(".").map(&:to_sym)
        target = parents.reduce(params) { |hash, key| hash[key] ||= {} }
        target[leaf] = globex_value(entry)
      end
      headers = {}
      headers["Authorization"] = "Bearer #{api_token}" if entry[:kind].to_s.start_with?("api")
      headers["Accept"] = "application/json" if path.start_with?("/api", "/kiosk/state", "/kiosk/heartbeat")
      process(verb.downcase.to_sym, path.sub(":token", globex_link_token), params: params, headers: headers)
      response
    end

    def globex_link_token
      @globex_link_token ||= with_tenant(globex) { VisitLink.issue!(visit: ctx[:records].fetch(Visit).globex, purpose: "sign") }.last
    end

    def assert_no_globex!(entry, markers = globex_markers)
      leaked = markers.select { |m| response.body.include?(m.to_s) }
      expect(leaked).to eq([]), "#{entry[:route]} laisse passer : #{leaked.inspect}"
    end

    before do
      map_groups!(acme)
      acme_kiosk
    end

    def check!(entry)
      kind = entry[:kind].to_s
      return if kind == "auth" && entry[:route].start_with?("DELETE") # déconnexion vérifiée en fin d'exemple

      if kind == "kiosk" && cookies["seuil_kiosk_device"].blank?
        post "/kiosk/activate", params: { code: acme_kiosk.issue_activation_code! }
      end
      perform(entry)
      expected = entry[:expect] || { "page" => 200, "resource" => 404, "api" => 200, "api_resource" => 404, "guest" => 200 }[kind]
      expect(response).to have_http_status(expected), "#{entry[:route]} → #{response.status}" if expected
      if kind == "guest_write"
        # Action portée par le lien de Globex : jamais une donnée d'Acme dans la réponse.
        expect(response.body).not_to include("Acme SA")
      elsif kind == "guest"
        # Le lien est celui de Globex : il cite Globex, jamais Acme.
        expect(response.body).to include("Globex SA")
        expect(response.body).not_to include("Acme SA")
      else
        assert_no_globex!(entry)
      end
      report << [ entry[:route], kind, response.status ]
    end

    def write_report!
      File.write(Rails.root.join("tmp/isolation_report.md"), <<~MD)
        # Rapport d'isolation (SECU-04) — #{Time.current.iso8601}

        Modèles scopés couverts par le jeu de données : #{ctx[:records].keys.map(&:name).sort.join(", ")}
        Canari Globex : #{ctx[:canary]} (absent de toutes les réponses ci-dessous)

        | Route | Type | Statut sous Acme |
        |---|---|---|
        #{report.map { |r| "| #{r[0]} | #{r[1]} | #{r[2]} |" }.join("\n")}
      MD
    end

    it "ne sert jamais une ligne Globex à une session Acme, un jeton Acme, un kiosque Acme ou un lien" do
      sign_in("b.keller")
      registry.each { |entry| check!(entry) }
      delete "/app/session"
      expect(response).to have_http_status(:found)
      expect(report.size).to eq(registry.size - 1)
      write_report!
    end

    it "prouve que le contrôle détecte une fuite : une réponse qui citerait Globex fait échouer la vérification" do
      sign_in("b.keller")
      get "/app"
      allow(response).to receive(:body).and_return("#{response.body} #{ctx[:canary]}")
      expect { assert_no_globex!({ route: "GET /app (simulé)" }) }.to raise_error(RSpec::Expectations::ExpectationNotMetError, /laisse passer/)
    end
  end
end
