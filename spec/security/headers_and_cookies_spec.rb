# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-02 (CSP stricte, cookies Secure et HttpOnly), SECU-05 (kiosque cloisonné), SECU-07
# (en-têtes de protection du top 10 OWASP). HSTS et redirection HTTPS : spec/security/production_config_spec.rb.
RSpec.describe "En-têtes de sécurité et cookies (SECU-02, SECU-07)", :roles, type: :request do
  let(:acme) { create(:tenant, :acme) }

  def csp = response.headers["Content-Security-Policy"].split(";").map(&:strip).to_h { |d| [ d.split.first, d.split.drop(1) ] }

  it "pose une CSP stricte et les en-têtes de protection sur le back-office, le kiosque et le lien visiteur" do
    %w[/app /kiosk /app/session/new].each do |path|
      get path
      expect(csp).to include("default-src" => [ "'self'" ], "object-src" => [ "'none'" ], "frame-ancestors" => [ "'none'" ],
                             "base-uri" => [ "'self'" ], "form-action" => [ "'self'" ]), path
      expect(csp["script-src"]).not_to include("'unsafe-inline'", "'unsafe-eval'")
      expect(response.headers).to include("X-Content-Type-Options" => "nosniff", "X-Frame-Options" => "SAMEORIGIN",
                                          "Referrer-Policy" => "strict-origin-when-cross-origin")
      expect(response.headers["Permissions-Policy"]).to include("camera=(self)", "microphone=()", "geolocation=()")
    end
  end

  it "protège aussi les fichiers publics (pages hors ligne et d'erreur) : CSP sans script en ligne, styles par empreinte" do
    %w[/app-emergency-offline.html /kiosk-offline.html /404.html /app-emergency-offline.js].each do |path|
      get path
      expect(response).to have_http_status(:ok), path
      expect(response.headers).to include("x-content-type-options" => "nosniff", "cross-origin-resource-policy" => "same-origin")
      expect(csp).to include("default-src" => [ "'none'" ], "script-src" => [ "'self'" ], "frame-ancestors" => [ "'none'" ])
      expect(csp["style-src"]).not_to include("'unsafe-inline'")
    end
    page = Rails.root.join("public/kiosk-offline.html").read[%r{<style>(.*?)</style>}m, 1]
    expect(csp["style-src"]).to include("'sha256-#{Base64.strict_encode64(Digest::SHA256.digest(page))}'")
  end

  it "pose les en-têtes de sécurité sur les réponses rendues hors contrôleur (404 de routage, refus 429)" do
    get "/api/inexistant"
    expect(response).to have_http_status(:not_found)
    expect(response.headers).to include("x-content-type-options" => "nosniff", "permissions-policy" => Seuil::StaticHeaders::PERMISSIONS)
    expect(csp).to include("default-src" => [ "'none'" ], "frame-ancestors" => [ "'none'" ])
  end

  it "isole l'origine contre les canaux auxiliaires (COOP, CORP)" do
    get "/app"
    expect(response.headers).to include("Cross-Origin-Opener-Policy" => "same-origin", "Cross-Origin-Resource-Policy" => "same-origin")
  end

  it "n'autorise aucun style en ligne hors développement (CSP stricte)" do
    get "/app"
    expect(csp["style-src"]).to eq([ "'self'" ])
  end

  it "pose le cookie de session HttpOnly, SameSite=Lax, et Secure en HTTPS" do
    map_groups!(acme)
    post "/app/session", params: { session: { login: "b.keller", password: SignInHelpers::FAKE_PASSWORDS.fetch("acme") } }, headers: { "HTTPS" => "on" }
    cookie = Array(response.headers["Set-Cookie"]).join("\n").lines.find { |c| c.start_with?("seuil_session=") }
    expect(cookie).to match(/httponly/i).and match(/samesite=lax/i).and match(/secure/i)
  end

  it "pose le cookie d'appareil du kiosque HttpOnly, SameSite=Strict, et Secure en HTTPS" do
    kiosk = create(:kiosk, site: create(:site, tenants: [ acme ]))
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }, headers: { "HTTPS" => "on" }
    cookie = Array(response.headers["Set-Cookie"]).join("\n").lines.find { |c| c.start_with?("seuil_kiosk_device=") }
    expect(cookie).to match(/httponly/i).and match(/samesite=strict/i).and match(/secure/i)
  end
end
