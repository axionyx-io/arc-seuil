# frozen_string_literal: true

module Seuil
  # « Vary: Accept-Encoding » sur toute réponse que Thruster peut compresser (lot du 11/12, item 12 ; limite mesurée le
  # 10/12 : Thruster compresse selon Accept-Encoding mais ne complète pas un Vary déjà posé par Rails, « Vary: Accept »,
  # « Accept-Language »… ; derrière un cache partagé, une réponse compressée pourrait alors être resservie à un client
  # qui ne sait pas la lire). Ruby pur : utilisé par Rails (config/application.rb, toute la pile) et par la porte de
  # l'installation (lib/seuil/installer/gate.rb, qui relaie l'assistant).
  # Compressible = tout type de contenu qui n'est pas déjà compressé (images hors SVG, audio, vidéo, polices WOFF,
  # archives) ; un Vary de trop ne coûte qu'une entrée de cache, un Vary manquant sert un contenu illisible.
  class VaryEncoding
    ALREADY_COMPRESSED = %r{\A(?:image/(?!svg\+xml)|audio/|video/|font/woff2?\b|application/(?:zip|gzip|x-gzip|zstd|x-7z-compressed|x-rar-compressed|x-bzip2|x-xz)\b)}i
    NO_BODY = [ 204, 205 ].freeze

    def self.compressible?(status, headers)
      return false if NO_BODY.include?(status.to_i) || status.to_i < 200
      # 304 : sans Content-Type ni corps, il doit porter le Vary de la réponse qu'il valide (revue de code 06h23, mesuré sur /up).
      return true if status.to_i == 304

      type = header(headers, "content-type").to_s
      !type.empty? && !type.match?(ALREADY_COMPRESSED)
    end

    # Ajoute Accept-Encoding au Vary existant (jamais en double, jamais à « * ») ; rend les en-têtes.
    def self.apply!(status, headers)
      return headers unless compressible?(status, headers)

      key = headers.keys.find { |name| name.to_s.casecmp?("vary") } || "vary"
      values = headers[key].to_s.split(",").map(&:strip).reject(&:empty?)
      return headers if values.include?("*") || values.any? { |value| value.casecmp?("Accept-Encoding") }

      headers[key] = (values << "Accept-Encoding").join(", ")
      headers
    end

    def self.header(headers, name)
      key = headers.keys.find { |candidate| candidate.to_s.casecmp?(name) }
      key && headers[key]
    end

    def initialize(app)
      @app = app
    end

    def call(env)
      status, headers, body = @app.call(env)
      [ status, self.class.apply!(status, headers), body ]
    end
  end
end
