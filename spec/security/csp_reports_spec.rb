# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-02 (CSP stricte : collecte des violations, G5 B14), SECU-08 (débit limité). Le journal ne
# garde ni jeton de lien, ni requête, ni chemin de la ressource bloquée. (passe WebKit) : rapports
# identiques dédoublonnés, une ligne par heure, la première toujours journalisée.
RSpec.describe "Collecte des violations de la CSP (SECU-02)", :frozen_clock, type: :request do
  let(:logged) { [] }
  let(:report) do
    { "csp-report" => { "document-uri" => "https://seuil.exemple.ch/visit/JETONSECRET123?lang=fr#x",
                        "violated-directive" => "style-src", "effective-directive" => "style-src-elem",
                        "blocked-uri" => "https://tiers.exemple.org/x.css?cle=secret" } }
  end

  before { allow(Rails.logger).to receive(:warn) { |line| logged << line } }

  def violations = logged.grep(/csp\.violation/).map { |line| JSON.parse(line) }

  it "annonce le point de collecte dans la CSP des pages et des fichiers publics" do
    [ "/app", "/kiosk-offline.html" ].each do |path|
      get path
      expect(response.headers["Content-Security-Policy"]).to include("report-uri /csp-reports"), path
    end
  end

  it "journalise une violation sans jeton, requête ni chemin de la ressource bloquée" do
    post "/csp-reports", params: report.to_json, headers: { "CONTENT_TYPE" => "application/csp-report" }
    expect(response).to have_http_status(:no_content)
    expect(violations).to eq([ { "event" => "csp.violation", "directive" => "style-src-elem",
                                 "blocked" => "https://tiers.exemple.org", "document" => "/visit/[jeton]" } ])
    expect(logged.join).not_to include("JETONSECRET123", "cle=secret", "lang=fr")
  end

  it "accepte le format Reporting API, ignore un corps illisible ou trop gros" do
    body = [ { "type" => "csp-violation", "body" => { "documentURL" => "https://h/app", "effectiveDirective" => "script-src-elem",
                                                      "blockedURL" => "inline" } } ]
    post "/csp-reports", params: body.to_json, headers: { "CONTENT_TYPE" => "application/reports+json" }
    post "/csp-reports", params: "{pas du json", headers: { "CONTENT_TYPE" => "application/csp-report" }
    post "/csp-reports", params: { "csp-report" => { "x" => "a" * 9000 } }.to_json, headers: { "CONTENT_TYPE" => "application/csp-report" }
    expect(response).to have_http_status(:no_content)
    expect(violations).to eq([ { "event" => "csp.violation", "directive" => "script-src-elem", "blocked" => "inline", "document" => "/app" } ])
  end

  describe "rapports identiques (WebKit signale chaque <select> en style-src-attr)" do
    let(:safari) { "Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1" }
    let(:select_report) do
      { "csp-report" => { "document-uri" => "https://h/app", "effective-directive" => "style-src-attr", "blocked-uri" => "inline",
                          "source-file" => "https://h/vite/assets/api.js", "script-sample" => "" } }
    end

    before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

    def send_report(body, ip: "10.0.0.1")
      post "/csp-reports", params: body.to_json, headers: { "CONTENT_TYPE" => "application/csp-report", "HTTP_USER_AGENT" => safari },
                           env: { "REMOTE_ADDR" => ip }
    end

    it "journalise 30 rapports identiques en UNE ligne, et toute autre directive ou page en une ligne de plus" do
      30.times { send_report(select_report) }
      expect(violations).to eq([ { "event" => "csp.violation", "directive" => "style-src-attr", "blocked" => "inline", "document" => "/app" } ])
      other_directive = select_report.deep_merge("csp-report" => { "effective-directive" => "script-src-elem" })
      other_page = select_report.deep_merge("csp-report" => { "document-uri" => "https://h/app/registry" })
      send_report(other_directive, ip: "10.0.0.2")
      send_report(other_page, ip: "10.0.0.2")
      expect(violations.map { |v| [ v["directive"], v["document"] ] })
        .to eq([ %w[style-src-attr /app], %w[script-src-elem /app], %w[style-src-attr /app/registry] ])
      expect(logged.join).not_to include("iPad", "api.js")
    end

    it "compte les répétitions dans le journal Rails (10e occurrence), sans donnée personnelle" do
      infos = []
      allow(Rails.logger).to receive(:info) { |line| infos << line }
      10.times { send_report(select_report) }
      expect(infos.grep(/csp\.repeated/).map { |l| JSON.parse(l).slice("count", "directive", "window") })
        .to eq([ { "count" => 10, "directive" => "style-src-attr", "window" => "1h" } ])
      expect(infos.join).not_to include("iPad")
    end

    it "journalise de nouveau la première occurrence après la fenêtre d'une heure" do
      send_report(select_report)
      travel 61.minutes
      send_report(select_report)
      expect(violations.size).to eq(2)
    end
  end

  it "limite le débit à 30 rapports par minute et par adresse" do
    statuses = Array.new(31) do
      post "/csp-reports", params: report.to_json, headers: { "CONTENT_TYPE" => "application/csp-report" }
      response.status
    end
    expect([ statuses.first(30).uniq, statuses.last ]).to eq([ [ 204 ], 429 ])
  end
end
