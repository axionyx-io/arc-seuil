# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-09, SECU-08 (départ de la connexion unique sous les mêmes limites que la connexion)
# Condition de l'acceptation du risque de découverte des domaines : on ne sonde pas les domaines
# en masse, et une connexion réussie remet les compteurs à zéro comme le formulaire de connexion.
RSpec.describe "Limites de débit de la connexion unique", :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:idp) { FakeOidc::Idp.new(name: "acme").stub! }
  let(:limits) { Seuil.config[:login] }

  before do
    resolve_idp_publicly!
    configure_oidc!(acme, idp)
    with_tenant(acme) { create(:group_role_mapping, group_dn: "oidc:grp", role: Role.built_in.find_by!(key: "reception")) }
  end

  it "par adresse IP : même seuil que la connexion (30 / 15 min), puis 429" do
    (limits[:max_attempts] * 6).times { |i| post "/app/sso", params: { email: "sonde-#{i}@domaine-#{i}.example" } }
    expect(response).to have_http_status(:unprocessable_content)
    post "/app/sso", params: { email: "encore@autre.example" }
    expect(response).to have_http_status(:too_many_requests)
  end

  it "par adresse e-mail : même seuil que le compte (5 / 15 min), puis 429 ; une connexion réussie remet à zéro" do
    limits[:max_attempts].times { post "/app/sso", params: { email: "bea.keller@acme.example" } }
    grant = idp.authorize(provider_url, "groups" => [ "grp" ])
    get "/app/sso/callback", params: { code: grant[:code], state: grant[:state] }
    expect(response).to redirect_to("/app")
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    expect(provider_url).to be_present # compteur remis à zéro par la connexion réussie
    (limits[:max_attempts] - 1).times { post "/app/sso", params: { email: "bea.keller@acme.example" } }
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    expect(response).to have_http_status(:too_many_requests)
  end

  it "les retours du fournisseur ont leur propre garde-fou et ne consomment pas le seuil du départ" do
    60.times { get "/app/sso/callback", params: { state: "x", code: "y" } }
    get "/app/sso/callback", params: { state: "x", code: "y" }
    expect(response).to have_http_status(:too_many_requests)
    post "/app/sso", params: { email: "bea.keller@acme.example" }
    expect(provider_url).to be_present
  end
end
