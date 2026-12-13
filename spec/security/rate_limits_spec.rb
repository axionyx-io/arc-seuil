# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-08 (limitation du débit sur la connexion, l'API et le kiosque, Rack::Attack), V2-17
# (contrôle de code m8 : l'éditeur actif du Studio ne prend pas de 429). Les limites
# fines des autres routes sont prouvées avec leur fonctionnalité (sessions, invitations, recherches, signatures…).
RSpec.describe "Limitation du débit : connexion, API, kiosque (SECU-08)", :frozen_clock, :roles, type: :request do
  let(:acme) { create(:tenant, :acme) }

  it "bloque la connexion après 5 essais pour un même identifiant" do
    5.times { post "/app/session", params: { session: { login: "b.keller", password: "faux" } } }
    post "/app/session", params: { session: { login: "b.keller", password: "faux" } }
    expect(response).to have_http_status(:too_many_requests)
  end

  it "bloque l'API au-delà de 300 requêtes par minute et par jeton" do
    token = with_tenant(acme) { ApiToken.issue!(tenant: acme, name: "Débit", scopes: %w[read]) }.last
    statuses = Array.new(301) do
      get "/api/v1/ping", headers: { "Authorization" => "Bearer #{token}" }
      response.status
    end
    expect([ statuses.first(300).uniq, statuses.last ]).to eq([ [ 200 ], 429 ])
  end

  it "bloque l'activation d'un kiosque au-delà de 10 essais par minute et par adresse" do
    statuses = Array.new(11) do
      post "/kiosk/activate", params: { code: "000000" }
      response.status
    end
    expect(statuses.last).to eq(429)
    expect(statuses.first(10)).not_to include(429)
  end

  it "aperçu et tablette simulée : 30 ouvertures par minute et par adresse, mais 300 appels de l'éditeur (m8)" do
    statuses = Array.new(31) do
      get "/kiosk/design/#{'x' * 40}"
      response.status
    end
    expect([ statuses.first(30).include?(429), statuses.last ]).to eq([ false, 429 ])
    Rack::Attack.cache.store.clear
    calls = Array.new(301) do
      get "/kiosk/state", headers: { "X-Seuil-Preview" => "jeton-de-l-editeur" }
      response.status
    end
    expect([ calls.first(300).include?(429), calls.last ]).to eq([ false, 429 ])
  end
end
