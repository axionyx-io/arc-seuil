# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-02, SECU-07 (audit neutre du 26/11, sécurité visible : les en-têtes du serveur exposaient
# le temps de traitement, X-Runtime, utile pour mesurer des écarts de temps). Plus aucune réponse ne le porte ; le
# plafond de taille des requêtes (Seuil::BodyLimit) reste en place, avant toute lecture du corps.
RSpec.describe "En-têtes : pas de temps de traitement exposé" do
  it "ne renvoie pas X-Runtime, sur la sonde, la borne et le back-office" do
    %w[/up /kiosk/activate /app/login].each do |path|
      get path
      expect(response.headers.keys.map(&:downcase)).not_to include("x-runtime"), path
    end
  end

  it "garde le plafond de taille des requêtes avant toute lecture du corps" do
    middlewares = Rails.application.middleware.map(&:klass)
    expect(middlewares).not_to include(Rack::Runtime)
    expect(middlewares.index(Seuil::BodyLimit)).to be < middlewares.index(Rack::MethodOverride)
  end
end
