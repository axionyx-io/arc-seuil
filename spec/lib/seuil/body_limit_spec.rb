# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-07 (plafond de taille des requêtes avant analyse) ; KIO-12 (vidéo des consignes jusqu'à
# 30 Mo : refusée à 6 Mo jusqu'au 13/11) ; VIS-13 (questionnaire : 10 documents de 5 Mo).
RSpec.describe Seuil::BodyLimit do
  let(:app) { ->(_env) { [ 200, {}, [ "ok" ] ] } }
  let(:limit) { described_class.new(app) }

  def call(method, path, bytes) = limit.call(Rack::MockRequest.env_for(path, method: method, "CONTENT_LENGTH" => bytes.to_s)).first

  it "refuse au-delà de 6 Mo partout, sauf sur les deux routes à plafond propre, toujours avant de lire le corps" do
    mb = 1024 * 1024
    expect(call("POST", "/app/admin/sites/x", 7 * mb)).to eq(413)
    expect(call("POST", "/app/admin/visitor_types/x/safety_video", 30 * mb)).to eq(200)
    expect(call("POST", "/app/admin/visitor_types/x/safety_video", 32 * mb)).to eq(413)
    expect(call("POST", "/visit/jeton/questionnaire", 50 * mb)).to eq(200)
    expect(call("POST", "/visit/jeton/questionnaire", 52 * mb)).to eq(413)
    expect(call("PATCH", "/visit/jeton/questionnaire", 7 * mb)).to eq(413)
    expect(call("POST", "/visit/jeton/signatures", 7 * mb)).to eq(413)
  end
end
