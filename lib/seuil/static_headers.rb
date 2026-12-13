# frozen_string_literal: true

require "base64"
require "digest"

module Seuil
  # En-têtes des fichiers publics servis par Rails (public/ : pages hors ligne et d'erreur, scripts, ressources Vite),
  # qui ne reçoivent pas les en-têtes par défaut des contrôleurs (SECU-02, SECU-07 ; analyse ZAP du lot 3). CSP stricte :
  # aucun script en ligne ; les blocs <style> des pages statiques sont autorisés par leur empreinte SHA-256, calculée au
  # démarrage (une page modifiée garde donc une politique exacte), jamais par 'unsafe-inline'. Polices de l'origine
  # seulement (pages d'erreur : police de l'application auto-hébergée dans public/fonts).
  module StaticHeaders
    PERMISSIONS = "camera=(self), microphone=(), geolocation=(), usb=(), payment=(), serial=(), bluetooth=(), fullscreen=(self)"

    module_function

    def headers(public_dir)
      {
        "x-content-type-options" => "nosniff",
        "permissions-policy" => PERMISSIONS,
        "cross-origin-resource-policy" => "same-origin",
        "referrer-policy" => "strict-origin-when-cross-origin",
        "content-security-policy" => csp(public_dir)
      }
    end

    def csp(public_dir)
      styles = Dir[File.join(public_dir, "*.html")].sort.flat_map { |page| File.read(page).scan(%r{<style>(.*?)</style>}m).flatten }
      hashes = styles.uniq.map { |css| "'sha256-#{Base64.strict_encode64(Digest::SHA256.digest(css))}'" }
      [ "default-src 'none'", "script-src 'self'", "style-src 'self' #{hashes.join(' ')}".strip, "font-src 'self'", "img-src 'self' data:",
        "connect-src 'self'", "frame-ancestors 'none'", "base-uri 'none'", "form-action 'none'", "report-uri /csp-reports" ].join("; ")
    end
  end
end

module Seuil
  # Filet le plus à l'extérieur de la pile Rack : toute réponse qui ne porte pas ses en-têtes de sécurité les reçoit
  # (pages d'erreur rendues par le middleware d'exceptions, refus 429 de Rack::Attack, ressources servies hors
  # contrôleur). Les réponses des contrôleurs gardent leur propre CSP (nonce, Action Cable) ; seules les absentes sont
  # complétées, avec la politique stricte des fichiers publics (analyse ZAP du lot 3).
  class SecurityHeaders
    def initialize(app, public_dir)
      @app = app
      @defaults = StaticHeaders.headers(public_dir).merge("cross-origin-opener-policy" => "same-origin")
    end

    def call(env)
      status, headers, body = @app.call(env)
      @defaults.each { |name, value| headers[name] = value unless header?(headers, name) }
      [ status, headers, body ]
    end

    private

    def header?(headers, name)
      headers.key?(name) || headers.keys.any? { |key| key.to_s.casecmp?(name) }
    end
  end
end
