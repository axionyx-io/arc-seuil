# frozen_string_literal: true

require "rails_helper"

# Détournement de WebSocket entre sites (CSWSH, G5 PC1) : une page d'un autre domaine ne peut pas ouvrir /cable avec
# le cookie de session d'un utilisateur ; seule l'origine de l'application est acceptée.
RSpec.describe ApplicationCable::Connection, "#allow_request_origin?" do # CSWSH
  def origin_allowed?(origin)
    env = Rack::MockRequest.env_for("https://seuil.acme.example/cable", "HTTP_HOST" => "seuil.acme.example", "HTTP_ORIGIN" => origin)
    described_class.new(ActionCable.server, env).send(:allow_request_origin?)
  end

  it "refuse une origine étrangère, une origine absente et un autre schéma, accepte l'origine de l'application" do
    expect(origin_allowed?("https://evil.example")).to be(false)
    expect(origin_allowed?("https://seuil.acme.example.evil.example")).to be(false)
    expect(origin_allowed?("http://seuil.acme.example")).to be(false)
    expect(origin_allowed?(nil)).to be(false)
    expect(origin_allowed?("https://seuil.acme.example")).to be(true)
  end

  it "ne désactive nulle part la protection et n'ouvre aucune origine en production" do
    expect(ActionCable.server.config.disable_request_forgery_protection).to be_falsey
    production = Rails.root.join("config/environments/production.rb").read
    expect(production).not_to match(/disable_request_forgery_protection\s*=\s*true/)
    expect(production).not_to match(/allowed_request_origins/)
  end
end
