# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-05, DISP-03, SECU-02 (GO d'Axionyx du 28/11 12h1x, lot C).
# Le serveur ne pose plus aucune clé : la clé de la copie hors ligne est générée par la page (non extractible, en
# IndexedDB). Le cookie `seuil_offline_id` ne porte qu'un marqueur de session sans secret, HMAC de la session et de
# l'entité sous une étiquette propre (jamais l'ancienne dérivation de clé « seuil/offline-emergency »). L'ancienne clé
# `seuil_offline_key` est effacée sur /app et sur « / » partout où le marqueur est posé ou retiré.
RSpec.describe "Marqueur de session de la copie hors ligne, sans secret", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before { map_groups!(acme) }

  def set_cookies = Array(response.headers["Set-Cookie"]).join("\n").split("\n")
  def marker_cookie = set_cookies.find { |c| c.start_with?("seuil_offline_id=") }
  def marker = marker_cookie&.[](/\Aseuil_offline_id=([0-9a-f]{64});/, 1)

  # Ancienne clé du lot 2 : HMAC de la session et de l'entité sous « seuil/offline-emergency ».
  def legacy_key(session, tenant)
    OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key("seuil/offline-emergency", 32), "#{session.id}:#{tenant.id}")
  end

  it "pose un marqueur sur /app seulement, jamais une valeur de clé, et efface l'ancienne clé sur /app et /" do
    sign_in("a.martin")
    get "/app"
    expect(marker).to be_present
    expect(marker_cookie.downcase).to include("path=/app", "samesite=strict", "expires=")
    session = Session.order(:id).last
    expect(marker).not_to eq(legacy_key(session, acme))
    legacy = set_cookies.select { |c| c.start_with?("seuil_offline_key=") }
    expect(legacy).not_to be_empty
    expect(legacy).to all(start_with("seuil_offline_key=;").and(match(/max-age=0/i)))
    expect(legacy.map(&:downcase)).to include(a_string_matching(%r{path=/app(;|\z)}), a_string_matching(%r{path=/(;|\z)}))
  end

  it "ne pose aucune valeur de clé dans les réponses de /app (accueil, liste, PDF, connexion, déconnexion, entité)" do
    user = sign_in("a.martin")
    map_groups!(globex)
    site = create(:site, tenants: [ acme ])
    seen = []
    add_globex = -> { with_tenant(globex) { RoleAssignment.create!(user: user, role: Role.find_by!(key: "reception"), source: "manual") } }
    [ -> { get "/app" }, -> { get "/app/emergency", as: :json }, -> { get "/app/emergency.pdf", params: { site: site.public_id, offline: 1 } },
      add_globex, -> { get "/app/tenant_selections" }, -> { post "/app/tenant_selections", params: { tenant_id: globex.public_id } },
      -> { get "/app" }, -> { delete "/app/session" }, -> { get "/app/session/new" } ].each do |step|
      step.call
      seen.concat(set_cookies)
    end
    session_ids = Session.pluck(:id)
    legacy = session_ids.flat_map { |id| [ acme, globex ].map { |t| legacy_key(Session.new(id: id), t) } }
    values = seen.map { |c| c[/\A[^=]+=([^;]*)/, 1].to_s }
    expect(values & legacy).to eq([])
    expect(seen.grep(/\Aseuil_offline_key=[^;]/)).to eq([])
    expect(seen.grep(/\Aseuil_offline_id=[0-9a-f]{64};/)).not_to be_empty
  end

  it "change de marqueur avec la session et avec l'entité, et le retire à la déconnexion" do
    user = sign_in("a.martin")
    get "/app"
    first = marker
    get "/app"
    expect(marker).to eq(first) # stable pour la même session et la même entité
    map_groups!(globex)
    with_tenant(globex) { RoleAssignment.create!(user: user, role: Role.find_by!(key: "reception"), source: "manual") }
    post "/app/tenant_selections", params: { tenant_id: globex.public_id }
    expect(set_cookies.grep(/\Aseuil_offline_id=;/)).not_to be_empty # retiré au changement d'entité
    get "/app"
    expect(marker).to be_present.and(satisfy { |m| m != first })
    second = marker
    delete "/app/session"
    expect(marker_cookie).to match(/\Aseuil_offline_id=;.*max-age=0/i)
    sign_in("a.martin")
    post "/app/tenant_selections", params: { tenant_id: acme.public_id } # deux entités : choix à la connexion
    get "/app"
    expect(marker).to be_present.and(satisfy { |m| ![ first, second ].include?(m) })
  end
end
