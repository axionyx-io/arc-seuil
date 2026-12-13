# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-02 (en-têtes HTTP). Lot du 11/12, item 12 (limite mesurée le 10/12, rapport §5) : Thruster
# compresse selon Accept-Encoding mais ne complète pas un Vary déjà posé (« Accept », « Accept-Language ») ; derrière
# un cache partagé, une réponse compressée pouvait être resservie à un client qui ne sait pas la lire. Contre-épreuve :
# sans Seuil::VaryEncoding (14b9cc34), les exemples de requête échouent (Vary sans Accept-Encoding).
RSpec.describe Seuil::VaryEncoding do
  def apply(status, headers) = described_class.apply!(status, headers)

  it "complète le Vary existant, sans doublon ni casse imposée, et le crée s'il manque" do
    expect(apply(200, { "content-type" => "text/html", "vary" => "Accept" })["vary"]).to eq("Accept, Accept-Encoding")
    expect(apply(200, { "Content-Type" => "application/json", "Vary" => "Accept-Language" })["Vary"]).to eq("Accept-Language, Accept-Encoding")
    expect(apply(200, { "content-type" => "text/css" })["vary"]).to eq("Accept-Encoding")
    expect(apply(200, { "content-type" => "text/html", "vary" => "accept-encoding" })["vary"]).to eq("accept-encoding")
    expect(apply(200, { "content-type" => "text/html", "vary" => "*" })["vary"]).to eq("*")
    # Vrai 304 (Rack::ConditionalGet) : ni Content-Type ni corps ; il garde le Vary de la réponse validée.
    expect(apply(304, { "vary" => "Accept, X-Requested-With" })["vary"]).to eq("Accept, X-Requested-With, Accept-Encoding")
  end

  it "laisse sans Vary ce qui est déjà compressé ou sans corps" do
    [ "image/png", "image/webp", "audio/ogg", "video/mp4", "font/woff2", "application/zip", "application/gzip" ].each do |type|
      expect(apply(200, { "content-type" => type })).not_to have_key("vary")
    end
    expect(apply(204, { "content-type" => "text/html" })).not_to have_key("vary")
    expect(apply(200, {})).not_to have_key("vary")
  end

  it "est en tête de la pile Rails, et la porte de l'installation passe par lui" do
    # Seul le relais du serveur Vite (développement et tests, absent de la production) peut le précéder.
    expect(Rails.application.middleware.map(&:klass).reject { |klass| klass.to_s == "ViteRuby::DevServerProxy" }.first).to eq(described_class)
    gate = File.read(Rails.root.join("lib/seuil/installer/gate.rb"))
    expect(gate).to include("Puma::Server.new(Seuil::VaryEncoding.new(gate)")
    require Rails.root.join("lib/seuil/installer/gate").to_s
    page = described_class.new(->(_env) { [ 503, { "content-type" => "text/html; charset=utf-8", "vary" => "Accept-Language" }, [ "" ] ] })
    expect(page.call({})[1]["vary"]).to eq("Accept-Language, Accept-Encoding")
  end
end
