# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-02. Lot du 11/12, item 12 : toute page dynamique porte « Vary: Accept-Encoding » en plus du
# Vary de Rails, contrôleurs, sonde et pages d'erreur comprises. ROUGE sans Seuil::VaryEncoding (14b9cc34).
RSpec.describe "Vary: Accept-Encoding" do
  def vary = response.headers["vary"].to_s.split(",").map(&:strip)

  it "sur une page du back-office, une réponse JSON, la sonde et une page introuvable" do
    get "/app/login"
    expect(vary).to include("Accept-Encoding")
    get "/up", headers: { "Accept" => "application/json" }
    expect(vary).to include("Accept-Encoding")
    get "/kiosk/config", headers: { "Accept" => "application/json" }
    expect(vary).to include("Accept-Encoding")
    get "/n-existe-pas"
    expect(vary).to include("Accept-Encoding")
  end

  it "sur un 304 (sans Content-Type), comme sur la réponse qu'il valide" do
    get "/up"
    etag = response.headers["etag"]
    get "/up", headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:not_modified)
    expect(vary).to include("Accept-Encoding")
  end
end
