# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : kiosques et jetons d'API (ADM-11, INT-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:acme_kiosk) { create(:kiosk, site: create(:site, tenants: [ acme ]), name: "Tablette Acme") }
  let!(:globex_kiosk) { create(:kiosk, site: create(:site, tenants: [ globex ]), name: "Tablette Globex") }

  before { map_groups!(acme) }

  it "laisse l'administrateur émettre un code d'activation et révoquer, sans voir les kiosques d'une autre entité" do
    sign_in("b.keller")
    get "/app/kiosks"
    expect(response.parsed_body["kiosks"].map { |k| k["name"] }).to eq([ "Tablette Acme" ])

    post "/app/kiosks/#{acme_kiosk.public_id}/activation_code"
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["code"]).to match(/\A[A-Z2-9]{8}\z/)

    post "/app/kiosks/#{globex_kiosk.public_id}/activation_code"
    expect(response).to have_http_status(:not_found)

    post "/app/kiosks/#{acme_kiosk.public_id}/revoke"
    expect(response.parsed_body["kiosk"]["active"]).to be(false)
    with_tenant(acme) { expect(AuditEvent.pluck(:action)).to include("kiosk.activation_code_issued", "kiosk.revoked") }
  end

  # Revue du 12/11 (T16) : la réception ne peut ni lister, ni émettre, ni révoquer un jeton, et rien n'est écrit.
  it "refuse à la réception les kiosques et tout accès aux jetons d'API : lister 403, émettre 403, révoquer 404" do
    token = with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Jeton admin", scopes: %w[read]).first }
    sign_in("a.martin")
    post "/app/kiosks/#{acme_kiosk.public_id}/activation_code"
    expect(response).to have_http_status(:not_found)
    get "/app/api_tokens", as: :json
    expect([ response.status, response.body ]).to match([ 403, satisfy { |body| !body.include?("Jeton admin") } ])
    expect { post "/app/api_tokens", params: { name: "Test" } }.not_to(change { with_tenant(acme) { ApiToken.count } })
    expect(response).to have_http_status(:forbidden)
    delete "/app/api_tokens/#{token.public_id}"
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { token.reload.revoked_at }).to be_nil
  end

  it "émet un jeton d'API montré une seule fois, utilisable sur /api/v1, puis révoqué" do
    sign_in("b.keller")
    post "/app/api_tokens", params: { name: "Intranet", scopes: %w[read] }
    expect(response).to have_http_status(:created)
    token = response.parsed_body["token"]
    expect(token).to start_with("seuil_")
    get "/app/api_tokens"
    expect(response.body).not_to include(token)

    get "/api/v1/ping", headers: { "Authorization" => "Bearer #{token}" }
    expect(response.parsed_body["tenant"]["name"]).to eq("Acme SA")

    delete "/app/api_tokens/#{with_tenant(acme) { ApiToken.find_by!(name: 'Intranet').public_id }}"
    expect(response.parsed_body["api_token"]["revoked_at"]).to be_present
    get "/api/v1/ping", headers: { "Authorization" => "Bearer #{token}" }
    expect(response).to have_http_status(:unauthorized)
  end

  # Règle 3 (docs/developpement.md, ADR-0004) : un jeton n'est jamais désigné par son id séquentiel, ni dans l'URL ni dans les réponses.
  it "désigne un jeton par son identifiant public : l'id séquentiel est refusé (404) et n'apparaît dans aucune réponse" do
    sign_in("b.keller")
    post "/app/api_tokens", params: { name: "Tableau de bord", scopes: %w[read] }
    created = response.parsed_body["api_token"]
    record = with_tenant(acme) { ApiToken.find_by!(name: "Tableau de bord") }
    expect(created.keys).not_to include("id")
    expect(created["public_id"]).to eq(record.public_id).and match(HasPublicId::UUID_FORMAT)
    get "/app/api_tokens"
    expect(response.parsed_body["api_tokens"].flat_map(&:keys).uniq).not_to include("id")

    delete "/app/api_tokens/#{record.id}"
    expect(response).to have_http_status(:not_found)
    expect(record.reload.revoked_at).to be_nil
    delete "/app/api_tokens/#{record.public_id}"
    expect(record.reload.revoked_at).to be_present
  end

  it "pose une politique de sécurité du contenu stricte avec nonce sur toutes les pages (SECU-02)" do
    sign_in("b.keller")
    get "/app"
    csp = response.headers["content-security-policy"]
    expect(csp).to include("default-src 'self'").and include("frame-ancestors 'none'").and include("object-src 'none'")
    expect(csp).to match(%r{script-src 'self' 'nonce-[A-Za-z0-9+/=]+'})
    get "/kiosk"
    expect(response.headers["content-security-policy"]).to include("form-action 'self'")
  end
end
