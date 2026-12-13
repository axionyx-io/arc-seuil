# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-05, DISP-03, SECU-02 (lot C). Le cookie de la copie d'urgence hors
# ligne était posé sur le chemin « / » : envoyé à chaque requête du kiosque, des pages visiteur /visit/:token et de
# l'API, et lisible par le script de ces pages. Il n'est plus posé que pour « /app » (la page du back-office et la page
# de repli que le service worker sert sous /app). Depuis le GO d'Axionyx du 28/11 12h1x, ce cookie n'est plus une
# clé mais le marqueur de session `seuil_offline_id` (sans secret) ; l'ancienne clé `seuil_offline_key` est effacée,
# de chemin /app comme de chemin « / ».
RSpec.describe "Cookie de la copie hors ligne limité à /app", :roles do
  let(:acme) { create(:tenant, :acme) }

  def set_cookies(name) = Array(response.headers["Set-Cookie"]).join("\n").split("\n").select { |c| c.start_with?("#{name}=") }

  before { map_groups!(acme) }

  it "pose le marqueur sur le seul chemin /app et efface l'ancienne clé de chemin / et /app" do
    sign_in("a.martin")
    get "/app"
    set = set_cookies("seuil_offline_id").find { |c| c.match?(/\Aseuil_offline_id=[0-9a-f]{64};/) }
    expect(set.downcase).to include("path=/app;").or end_with("path=/app")
    expect(set.downcase).to include("samesite=strict", "expires=")
    legacy = set_cookies("seuil_offline_key").map(&:downcase)
    expect(legacy).to all(start_with("seuil_offline_key=;").and(include("max-age=0")))
    expect(legacy).to include(a_string_matching(%r{path=/(;|\z)}), a_string_matching(%r{path=/app(;|\z)}))
  end

  it "n'envoie le marqueur ni l'ancienne clé hors de /app (kiosque, page visiteur, API)" do
    sign_in("a.martin")
    get "/app"
    get "/app/emergency", as: :json
    expect(request.cookies["seuil_offline_id"]).to match(/\A[0-9a-f]{64}\z/)
    expect(request.cookies["seuil_offline_key"]).to be_nil
    [ "/kiosk", "/visit/jeton-inconnu", "/api/v1/visits" ].each do |path|
      get path
      expect(request.cookies["seuil_offline_id"]).to be_nil, path
      expect(request.cookies["seuil_offline_key"]).to be_nil, path
    end
  end

  it "retire le marqueur de /app à la déconnexion" do
    sign_in("a.martin")
    get "/app"
    delete "/app/session"
    cleared = set_cookies("seuil_offline_id").select { |c| c.start_with?("seuil_offline_id=;") }.map(&:downcase)
    expect(cleared).to include(a_string_matching(%r{path=/app(;|\z)}))
  end
end
