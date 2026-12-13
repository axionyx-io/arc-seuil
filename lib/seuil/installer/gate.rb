# frozen_string_literal: true

# Porte de web (compose.community.yaml) : Thruster tient le port publié (8080) du premier au dernier instant (Axionyx
# 10/12 07h57) ; derrière lui, sur 127.0.0.1:3000 (TARGET_PORT) seulement, cette porte relaie chaque requête
# /install* vers l'assistant (service installer, réseau interne, jamais publié) tant que /config/migrated ne porte pas
# l'empreinte du schéma de CETTE image ; sans assistant joignable, ou installation finie pour tout chemin hors /install,
# page « Arc Seuil démarre » (503, rechargée toutes les 5 s, langue de l'installation sinon Accept-Language).
# Dès que migrate a écrit le bon marqueur, la porte s'arrête (code 0) et bin/seuil-boot lance Rails sur le même port
# interne ; pendant son démarrage, Thruster sert sa page 502, écrite par « gate.rb --starting-page » (mêmes textes).
# Une seule commande suffit donc : docker compose -f compose.community.yaml up -d.
# Ruby pur : ni Rails ni base, ni secret de migration (web ne monte que seuil_config, en lecture seule).
require "bundler/setup"
require "uri"
require "yaml"
require "net/http"
require "zlib"
require_relative "../http"
require_relative "headers" # Permissions-Policy commune à l'assistant
require_relative "config_store" # Ruby pur (pas de Rails) : prédicat ready_for_app?, partagé avec server.rb
require_relative "../vary_encoding" # Vary: Accept-Encoding (Thruster compresse ; lot du 11/12, item 12)
require "puma"
require "puma/server"
require "rack"

module Seuil
  module Installer
    class Gate
      # Seule cible : l'assistant, fixée ici (liste fermée de Seuil::Http::INTERNAL_TARGETS), jamais tirée de la requête.
      UPSTREAM = URI("http://installer:8080").freeze
      METHODS = { "GET" => Net::HTTP::Get, "HEAD" => Net::HTTP::Head, "POST" => Net::HTTP::Post }.freeze
      MAX_BODY = 64 * 1024 # formulaires de l'assistant : quelques centaines d'octets
      INSTALL_PATH = %r{\A/install(?:/[A-Za-z0-9][A-Za-z0-9._-]*)*\z} # jamais de segment « . » ni « .. »
      HOP_BY_HOP = %w[connection keep-alive proxy-authenticate proxy-authorization te trailer transfer-encoding upgrade
                      host content-length].freeze
      # En-têtes relayés (liste fermée) ; Host n'est jamais transmis (Net::HTTP pose celui de l'assistant).
      FORWARDED_REQUEST = %w[CONTENT_TYPE HTTP_COOKIE HTTP_ACCEPT HTTP_ACCEPT_LANGUAGE HTTP_USER_AGENT HTTP_X_FORWARDED_PROTO
                             HTTP_ORIGIN HTTP_REFERER].freeze
      # Page d'attente dans la langue choisie à l'installation (marqueur installed), sinon Accept-Language parmi FR, DE,
      # EN ; repli FR (Axionyx 10/12 07h31, mineur revue de code (b)). Titres repris de done.starting (locales.yml).
      LANGS = %w[fr de en].freeze
      STARTING_TEXT = {
        "fr" => [ "Arc Seuil démarre…", "Cette page se recharge seule toutes les 5 secondes." ],
        "de" => [ "Arc Seuil startet…", "Diese Seite lädt sich alle 5 Sekunden selbst neu." ],
        "en" => [ "Arc Seuil is starting…", "This page reloads itself every 5 seconds." ]
      }.freeze
      def self.starting_html(lang, paragraphs)
        <<~HTML
          <!DOCTYPE html><html lang="#{lang}"><head><meta charset="utf-8"><meta http-equiv="refresh" content="5; url=/">
          <meta name="viewport" content="width=device-width, initial-scale=1"><title>Arc Seuil</title></head>
          <body><main>#{paragraphs}
          <p>docker compose -f compose.community.yaml logs installer migrate web</p></main></body></html>
        HTML
      end
      STARTING = STARTING_TEXT.to_h { |lang, (title, text)| [ lang, starting_html(lang, "<h1>#{title}</h1><p>#{text}</p>") ] }.freeze
      # Page des codes pas encore rendue (Axionyx 08h29 (3)) : la porte garde la main et le dit, avec le lien ; le contrôle
      # du propriétaire de /install/done (session de l'assistant) reste la seule garde.
      # Suite de la ligne (Axionyx 10/12 10h31-10h32) : l'assistant peut ne plus répondre ; commande nue (la porte ne
      # connaît ni identifiant ni nom ; arguments dans la documentation).
      PENDING_TEXT = {
        "fr" => "Les informations de l'administrateur n'ont pas encore été affichées : ouvrez",
        "de" => "Die Angaben des Administrators wurden noch nicht angezeigt: öffnen Sie",
        "en" => "The administrator's details have not been shown yet: open"
      }.freeze
      PENDING_AFTER = {
        "fr" => "(si cette page ne répond pas, créez un accès de secours avec seuil:rescue_account).",
        "de" => "(antwortet diese Seite nicht, erstellen Sie einen Notfallzugang mit seuil:rescue_account).",
        "en" => "(if this page does not respond, create an emergency access with seuil:rescue_account)."
      }.freeze
      STARTING_PENDING = STARTING_TEXT.to_h do |lang, (title, text)|
        line = %(#{PENDING_TEXT.fetch(lang)} <a href="/install/done">/install/done</a> #{PENDING_AFTER.fetch(lang)})
        [ lang, starting_html(lang, %(<h1>#{title}</h1><p>#{text}</p><p>#{line}</p>)) ]
      end.freeze
      # Assistant CONNU injoignable (connexion refusée) pendant que les codes attendent : le lien ne mènerait nulle part ;
      # page sans lien, avec done.expired de l'assistant (une seule source, lue UNE fois au chargement : constante ;
      # revue de code 09h31 point B, Axionyx 10h32).
      # Repli si locales.yml manque ou n'a pas la clé : la porte DOIT démarrer (sinon web ne démarre pas) ; même texte,
      # égalité vérifiée par la spec (revue de code 09h35, mineur 1).
      EXPIRED_FALLBACK = {
        "fr" => "Les informations de l'administrateur ne sont plus disponibles : créez un accès de secours avec seuil:rescue_account (voir la documentation).",
        "de" => "Die Angaben des Administrators sind nicht mehr verfügbar: Erstellen Sie einen Notfallzugang mit seuil:rescue_account (siehe Dokumentation).",
        "en" => "The administrator's details are no longer available: create an emergency access with seuil:rescue_account (see the documentation)."
      }.freeze
      def self.expired_text(path)
        locales = YAML.safe_load_file(path)
        LANGS.to_h { |lang| [ lang, locales.fetch(lang).fetch("done").fetch("expired").to_s ] }.freeze
      rescue SystemCallError, Psych::Exception, KeyError, NoMethodError, TypeError
        EXPIRED_FALLBACK
      end
      EXPIRED_TEXT = expired_text(File.join(__dir__, "locales.yml"))
      STARTING_EXPIRED = STARTING_TEXT.to_h do |lang, (title, text)|
        [ lang, starting_html(lang, %(<h1>#{title}</h1><p>#{text}</p><p>#{EXPIRED_TEXT.fetch(lang)}</p>)) ]
      end.freeze
      # /up bloqué (Axionyx 10/12 15h52 et 15h52 bis, revue de code 14h52) : installée, codes remis (handed_over?) et l'application
      # toujours pas prête depuis plus de SEUIL_GATE_UNHEALTHY_AFTER minutes → 503, le conteneur web devient « unhealthy ».
      # Corps sans secret ni valeur lue : la durée (entier validé) et la commande à lancer.
      UNHEALTHY_AFTER_DEFAULT = 15 # minutes
      UNHEALTHY_AFTER_MAX = 1440 # minutes (24 h) : au-delà, « jamais malsain » en pratique (revue de code 14h55 (b), Axionyx 15h56)
      UNHEALTHY_TEXT = "Arc Seuil est installé mais n'a toujours pas démarré depuis plus de %<m>d min / Arc Seuil ist " \
                       "installiert, startet aber seit mehr als %<m>d Min. nicht / Arc Seuil is installed but has not " \
                       "started for more than %<m>d min : docker compose -f compose.community.yaml logs migrate web jobs\n"
      # SEUIL_GATE_UNHEALTHY_AFTER, en MINUTES : entier de 1 à 1440 ; vide, 0, négatif, non numérique ou au-delà du
      # plafond → défaut (0 voudrait dire « jamais sain », une valeur énorme « jamais malsain »).
      def self.unhealthy_after_minutes(value)
        minutes = Integer(value.to_s.strip, 10, exception: false)
        minutes&.between?(1, UNHEALTHY_AFTER_MAX) ? minutes : UNHEALTHY_AFTER_DEFAULT
      end

      # Langue inconnue (Thruster lit sa page au démarrage, avant le choix de langue d'une première installation) : les trois.
      STARTING_ALL = starting_html("fr", STARTING_TEXT.map do |lang, (title, text)|
        %(<section lang="#{lang}"><h1>#{title}</h1><p>#{text}</p></section>)
      end.join).freeze

      # Page 502 de Thruster (BAD_GATEWAY_PAGE, bin/seuil-boot web) : constantes seules, jamais une valeur lue.
      def self.starting_page(lang) = LANGS.include?(lang) ? STARTING.fetch(lang) : STARTING_ALL

      # « de-CH,de;q=0.9,en;q=0.8 » → « de » : la première langue connue par poids décroissant (ordre gardé à poids égal).
      def self.accept_language(header)
        ranges = header.to_s.split(",").each_with_index.map do |part, index|
          tag, *params = part.split(";").map(&:strip)
          q = params.find { |param| param.start_with?("q=") }&.delete_prefix("q=")
          [ tag.to_s.downcase[/\A[a-z]+/], q ? q.to_f : 1.0, index ]
        end
        best = ranges.select { |code, q, _| LANGS.include?(code) && q.positive? }.min_by { |_, q, index| [ -q, index ] }
        best ? best.first : "fr"
      end

      # Langue notée dans /config/installed (« heure langue », ConfigStore#mark_installed!). Ancien format (heure seule),
      # fichier absent, illisible ou valeur hors liste : nil (la porte se rabat sur Accept-Language). Jamais recopiée
      # telle quelle : seule une valeur de LANGS sort d'ici.
      def self.marker_lang(path)
        found = File.read(path, 64).to_s.split[1]
        LANGS.find { |code| code == found }
      rescue SystemCallError
        nil
      end

      # installed : vrai dès que l'assistant a posé /config/installed (installation finie, migrations en cours) ;
      # installed_lang : langue notée dans ce marqueur (nil si absente ou illisible).
      # codes_pending : vrai tant que la page des codes n'a pas été rendue (ConfigStore#handed_over? faux après installed).
      # unhealthy_after : minutes ; clock : horloge MONOTONE en secondes (injectée en spec). La porte ne tourne que tant que
      # l'application n'est pas prête (elle s'arrête dès ready_for_app?, Rails prend alors /up) : « non prête » va de soi.
      def initialize(timeout: 120, installed: -> { false }, installed_lang: -> { nil }, codes_pending: -> { false },
                     unhealthy_after: UNHEALTHY_AFTER_DEFAULT, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
        @timeout = timeout
        @installed = installed
        @installed_lang = installed_lang
        @codes_pending = codes_pending
        @unhealthy_after = unhealthy_after
        @clock = clock
        @blocked_since = nil
        @blocked_lock = Mutex.new
      end

      def call(env)
        request = Rack::Request.new(env)
        path = request.path_info
        # /up : la porte vit (installation ou migrations en cours) ; le conteneur reste « healthy » (revue de code i-m7), sauf
        # installation bloquée (blocked_too_long?).
        return up if path == "/up"
        # Rien d'autre que /install et /install/* n'est relayé (G5 19:37Z (b), revue de code i-m5). Installation finie :
        # « Ouvrir Arc Seuil » cliqué avant la fin des migrations montre l'attente, jamais un
        # retour vers l'assistant.
        unless path.match?(INSTALL_PATH)
          return starting(request) if @installed.call

          return [ 303, headers("text/plain").merge("location" => "/install"), [] ]
        end
        return [ 405, headers("text/plain"), [ "Method Not Allowed\n" ] ] unless METHODS.key?(request.request_method)

        body = request.body&.read(MAX_BODY + 1).to_s
        return [ 413, headers("text/plain"), [ "Payload Too Large\n" ] ] if body.bytesize > MAX_BODY

        forward(request, body)
      # Assistant CONNU absent (refusé, hôte ou réseau injoignable, nom retiré du DNS de compose quand il est arrêté) :
      # « plus disponibles » est vrai. Délai ou connexion coupée (à-coup, secrets intacts) : présumé vivant, lien gardé
      # (revue de code 09h35, mineur 2). Toute autre panne du relais (connexion coupée ou réinitialisée pendant la requête, délai,
      # réponse malformée ou tronquée) : présumé vivant aussi, jamais un 500 ; l'ordre des clauses compte (les 4 « absents »
      # sont des SystemCallError ou SocketError). Erreurs de programmation (ArgumentError, Seuil::Http::Refused,
      # NoMethodError) : non rattrapées, un 500 les montre (revue de code 09h38).
      rescue Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ENETUNREACH, SocketError
        starting(request, reachable: false)
      # Net::HTTPBadResponse et Net::HTTPHeaderSyntaxError descendent de StandardError, PAS de Net::ProtocolError
      # (net-http livré) : nommées.
      rescue SystemCallError, Timeout::Error, IOError, Net::ProtocolError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError,
             Zlib::Error
        starting(request)
      end

      private

      def up
        return [ 503, headers("text/plain"), [ format(UNHEALTHY_TEXT, m: @unhealthy_after) ] ] if blocked_too_long?

        [ 200, headers("text/plain"), [ "installation en cours\n" ] ]
      end

      # N compté depuis le PREMIER instant où la porte voit « installée, codes remis » (arbitrage Axionyx 15h52, revue de code
      # 14h52 (2)) : jamais pendant l'attente volontaire des codes (codes-shown, codes-lost ou DONE_TTL) ; remis à zéro
      # si la porte en sort. Relevé à chaque /up (sonde de santé toutes les 15 s).
      def blocked_too_long?
        blocked = @installed.call && !@codes_pending.call
        @blocked_lock.synchronize do
          now = @clock.call
          @blocked_since = blocked ? (@blocked_since || now) : nil
          blocked && now - @blocked_since > @unhealthy_after * 60
        end
      end

      # reachable : faux quand la porte SAIT l'assistant injoignable (relais refusé) ; vrai sinon (présumé vivant).
      def starting(request, reachable: true)
        pages = if @installed.call && @codes_pending.call then reachable ? STARTING_PENDING : STARTING_EXPIRED
        else STARTING
        end
        [ 503, headers("text/html; charset=utf-8").merge("vary" => "Accept-Language"), [ pages.fetch(lang(request)) ] ]
      end

      def lang(request)
        chosen = @installed_lang.call
        return chosen if LANGS.include?(chosen)

        self.class.accept_language(request.get_header("HTTP_ACCEPT_LANGUAGE"))
      end

      def forward(request, body)
        upstream = METHODS.fetch(request.request_method).new(request.fullpath)
        FORWARDED_REQUEST.each do |key|
          value = request.get_header(key)
          upstream[key.delete_prefix("HTTP_").tr("_", "-")] = value if value
        end
        upstream.body = body if upstream.request_body_permitted?
        response = Seuil::Http.start(UPSTREAM, mode: :internal, open_timeout: 2, read_timeout: @timeout) { |http| http.request(upstream) }
        out = {}
        response.each_header { |key, value| out[key] = value unless HOP_BY_HOP.include?(key) || key == "set-cookie" }
        set_cookies = response.get_fields("set-cookie")
        out["set-cookie"] = set_cookies if set_cookies
        [ response.code.to_i, out, [ response.body.to_s ] ]
      end

      def headers(type) = { "content-type" => type, "cache-control" => "no-store", "x-frame-options" => "DENY",
                            "content-security-policy" => "default-src 'none'; frame-ancestors 'none'",
                            "permissions-policy" => Headers::PERMISSIONS_POLICY }
    end
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  # /config est monté en LECTURE SEULE dans web : la porte lit migrated, installed et codes-shown, n'écrit jamais.
  store = Seuil::Installer::ConfigStore.new(ENV.fetch("SEUIL_CONFIG_DIR", "/config"))
  marker = store.migrated_path
  installed = store.marker_path
  # bin/seuil-boot web : page 502 de Thruster, dans la langue du marqueur s'il existe, sinon les trois.
  if ARGV[0] == "--starting-page"
    path = ARGV.fetch(1)
    File.write("#{path}.tmp", Seuil::Installer::Gate.starting_page(Seuil::Installer::Gate.marker_lang(installed)))
    File.rename("#{path}.tmp", path)
    exit 0
  end
  version = ARGV.fetch(0)
  # Rails ne prend le port qu'une fois le schéma appliqué ET la page des codes rendue (ou DONE_TTL) : Axionyx 08h28.
  ready = -> { store.ready_for_app?(version) }
  exit 0 if ready.call

  unhealthy_after = Seuil::Installer::Gate.unhealthy_after_minutes(ENV.fetch("SEUIL_GATE_UNHEALTHY_AFTER", nil))
  puts "[web] /up passe à 503 (conteneur « unhealthy ») si l'installation reste bloquée plus de #{unhealthy_after} min " \
       "après la remise des codes (SEUIL_GATE_UNHEALTHY_AFTER, minutes)"
  gate = Seuil::Installer::Gate.new(installed: -> { File.exist?(installed) },
                                    installed_lang: -> { Seuil::Installer::Gate.marker_lang(installed) },
                                    codes_pending: -> { !store.handed_over? }, unhealthy_after: unhealthy_after)
  server = Puma::Server.new(Seuil::VaryEncoding.new(gate), nil, min_threads: 1, max_threads: 8, log_writer: Puma::LogWriter.null)
  # Boucle locale seulement : seul Thruster (même conteneur) la joint (Axionyx 10/12 07h57, condition 1).
  server.add_tcp_listener("127.0.0.1", Integer(ENV.fetch("TARGET_PORT", "3000")))
  server.run
  stop = Queue.new
  %w[TERM INT].each { |signal| trap(signal) { Thread.new { stop << 1 } } }
  waited = 0
  until ready.call || !stop.empty?
    if (waited % 30).zero?
      puts "[web] en attente de l'installation, des migrations (#{marker}, schéma #{version}) et de la page des codes ; " \
           "docker compose -f compose.community.yaml logs installer"
    end
    sleep 2
    waited += 2
  end
  server.stop(true)
  exit(stop.empty? ? 0 : 1)
end
