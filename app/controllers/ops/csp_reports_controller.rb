# frozen_string_literal: true

module Ops
  # Collecte des violations de la politique de sécurité du contenu (SECU-02 ; G5 B14) : `report-uri /csp-reports` de la
  # CSP. Le navigateur envoie un rapport JSON (application/csp-report, ou application/reports+json pour Reporting API).
  # Rien n'est stocké : une ligne de journal par violation, sans donnée personnelle ni secret. Seuls la directive,
  # l'ORIGINE de la ressource bloquée et le CHEMIN du document sont gardés, jetons de lien masqués (/visit/<jeton>),
  # sans requête ni fragment. Corps limité à 8 Kio, débit limité (rack_attack.rb). Toujours 204.
  #
  # Rapports identiques dédoublonnés (passe WebKit : WebKit signale une violation style-src-attr
  # pour CHAQUE <select>, arbre interne du moteur) : même directive, même page, même source, même extrait et même agent
  # utilisateur = UNE ligne csp.violation par fenêtre d'une heure ; la première occurrence est TOUJOURS journalisée, une
  # autre directive, une autre page ou une autre source aussi. Les répétitions ne sont que comptées (cache Rails, clé
  # condensée : ni agent utilisateur ni donnée personnelle stockés), et le compte paraît dans le journal Rails
  # (csp.repeated) à la 10e, 100e, 1000e… occurrence de la fenêtre.
  class CspReportsController < ActionController::API
    MAX_BYTES = 8 * 1024
    TOKEN_PATH = %r{\A/(visit|kiosk/activate)/[^/]+}
    DEDUP_WINDOW = 1.hour

    def create
      raw = request.body.read(MAX_BYTES + 1).to_s
      reports(raw).first(5).each { |report| record(report) } if raw.bytesize <= MAX_BYTES
      head :no_content
    end

    private

    def record(report)
      line = summary(report)
      count = occurrences(line, report)
      if count <= 1
        Rails.logger.warn({ event: "csp.violation" }.merge(line).to_json)
      elsif Math.log10(count).then { |l| l == l.floor }
        Rails.logger.info({ event: "csp.repeated", count: count, window: "1h" }.merge(line).to_json)
      end
    end

    # Compte de ce rapport dans la fenêtre (1 = première occurrence). Sans cache utilisable, chaque rapport compte pour 1 :
    # rien n'est jamais caché faute de compteur.
    def occurrences(line, report)
      source = path(field(report, "source-file", "sourceFile")) + "|" + origin(field(report, "source-file", "sourceFile"))
      sample = field(report, "script-sample", "sample").to_s.first(40)
      key = Digest::SHA256.hexdigest([ line[:directive], line[:blocked], line[:document], source, sample, request.user_agent.to_s ].join("\n"))
      Rails.cache.increment("csp-report:#{key}", 1, expires_in: DEDUP_WINDOW).to_i.clamp(1..)
    rescue StandardError
      1
    end

    def reports(raw)
      parsed = JSON.parse(raw)
      list = parsed.is_a?(Array) ? parsed.map { |r| r["body"] } : [ parsed["csp-report"] ]
      list.select { |r| r.is_a?(Hash) }
    rescue JSON::ParserError
      []
    end

    def summary(report)
      { directive: field(report, "effective-directive", "effectiveDirective", "violated-directive").to_s.first(60),
        blocked: origin(field(report, "blocked-uri", "blockedURL")), document: path(field(report, "document-uri", "documentURL")) }
    end

    def field(report, *keys) = keys.lazy.map { |k| report[k] }.find(&:present?)

    def origin(value)
      uri = URI.parse(value.to_s)
      uri.host ? "#{uri.scheme}://#{uri.host}" : value.to_s.first(20)
    rescue URI::InvalidURIError
      "invalide"
    end

    def path(value)
      URI.parse(value.to_s).path.to_s.sub(TOKEN_PATH, '/\1/[jeton]').first(120)
    rescue URI::InvalidURIError
      "invalide"
    end
  end
end
