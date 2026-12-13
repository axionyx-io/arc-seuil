# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-01, KIO-15, §7.5 (refonte visuelle du 27/11, point 24 : l'icône du kiosque sur l'écran
# d'accueil de l'iPad était le rond rouge provisoire du lot 0, et /apple-touch-icon.png répondait 404). L'icône d'Arc
# Seuil est servie en SVG et en PNG (512, 192, 180 pour iOS), déclarée par le manifeste et par chaque page.
RSpec.describe "Icônes de l'application et du kiosque (point 24)" do
  it "sert l'icône d'Arc Seuil, jamais le rond rouge provisoire" do
    svg = Rails.root.join("public/icon.svg").read
    expect(svg).not_to include('fill="red"')
    expect(svg).to include('aria-label="Arc Seuil"')
    { "icon.png" => 512, "icon-192.png" => 192, "apple-touch-icon.png" => 180 }.each do |file, size|
      png = Rails.root.join("public", file).binread
      expect(png[12, 4]).to eq("IHDR"), file
      expect(png[16, 8].unpack("NN")).to eq([ size, size ]), file
    end
  end

  it "déclare l'icône d'écran d'accueil iOS et les tailles du manifeste" do
    get "/manifest.json"
    icons = JSON.parse(response.body)["icons"]
    expect(icons.map { |i| [ i["src"], i["sizes"] ] }).to include([ "/icon-192.png", "192x192" ], [ "/icon.png", "512x512" ])
    get "/kiosk"
    expect(response.body).to include('<link rel="apple-touch-icon" href="/apple-touch-icon.png">')
    get "/app/session/new"
    expect(response.body).to include('<link rel="apple-touch-icon" href="/apple-touch-icon.png">')
  end
end
