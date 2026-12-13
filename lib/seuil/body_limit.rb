# frozen_string_literal: true

module Seuil
  # Plafond de taille des requêtes (relecture b18), avant que Rack n'écrive un envoi multipart sur disque : le plus
  # gros fichier accepté ailleurs fait 5 Mo (plans, fond, documentation sécurité). Au-delà : 413. Deux routes ont leur
  # propre plafond, lu sur le seul chemin, toujours avant l'analyse du corps (G5 du 13/11) :
  # - vidéo des consignes de sécurité (KIO-12, 30 Mo) : sans exception, toute vidéo de plus de 6 Mo était refusée ici ;
  # - questionnaire de pré-visite (VIS-13) : 10 documents de 5 Mo au plus, plus les réponses ; borné aussi en débit
  #   par jeton et par adresse (config/initializers/rack_attack.rb).
  # Le proxy TLS doit porter le plus grand de ces plafonds (docs/installation.md).
  class BodyLimit
    MAX_BYTES = 6 * 1024 * 1024
    ROUTES = [
      [ %r{\A/app/admin/visitor_types/[^/]+/safety_video\z}, 31 * 1024 * 1024 ],
      [ %r{\A/visit/[^/]+/questionnaire\z}, 51 * 1024 * 1024 ]
    ].freeze

    def initialize(app, max_bytes: MAX_BYTES)
      @app = app
      @max_bytes = max_bytes
    end

    def call(env)
      length = env["CONTENT_LENGTH"].to_i
      return [ 413, { "content-type" => "application/json" }, [ '{"error":"payload_too_large"}' ] ] if length > limit_for(env)

      @app.call(env)
    end

    private

    def limit_for(env)
      return @max_bytes unless env["REQUEST_METHOD"] == "POST"

      ROUTES.find { |pattern, _| pattern.match?(env["PATH_INFO"].to_s) }&.last || @max_bytes
    end
  end
end
