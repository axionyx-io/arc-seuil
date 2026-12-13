# frozen_string_literal: true

require "erb"
require "yaml"
require "securerandom"
require "openssl"
require "uri"
require "rack"
require_relative "config_store"
require_relative "headers"
require_relative "database_check"
require_relative "forms"
require_relative "runner"

module Seuil
  module Installer
    # Assistant d'installation web (points 21-22, docs/installation-assistant.md). Application Rack autonome, sans Rails
    # ni ActiveRecord : elle tourne avant que la base existe. Servie par bin/seuil-boot tant que /config/installed manque,
    # jamais ensuite (Rails n'a aucune route /install).
    #
    # Sécurité :
    # - jeton d'installation (32 octets, mémoire seule, écrit sur la sortie du conteneur), comparé à temps constant ;
    #   10 jetons faux → assistant bloqué 15 min ;
    # - ensuite session côté serveur (cookie aléatoire HttpOnly, SameSite=Strict, Secure en https), jeton CSRF par session ;
    # - réponses no-store, CSP sans script ni style en ligne, cadres refusés ;
    # - refus de toute installation sur une base non vide (installation interrompue : message de reprise), ou une fois
    #   le marqueur `installed` écrit ; une seule installation à la fois (verrou de fichier, ConfigStore#with_lock).
    class App
      LOCALES = YAML.safe_load_file(File.join(__dir__, "locales.yml")).freeze
      LANGS = %w[fr de en].freeze
      MAX_FAILURES = 10
      LOCK_SECONDS = 15 * 60
      DONE_TTL = ConfigStore::DONE_TTL
      # MySQL pas encore prêt (Axionyx 10/12 09h52-09h53) : page d'attente rechargée chaque seconde, un essai de connexion
      # (2 s au plus) par seconde et par session, 30 s au plus depuis le clic (horloge du serveur).
      DB_WAIT_LIMIT = 30
      DB_RETRY_TIMEOUT = 2
      # Double clic sur « Afficher » (revue de code 10h36, Axionyx 11h36) : le POST rejoué par la MÊME session avec le MÊME jeton
      # CSRF reçoit la MÊME page des codes pendant 30 s ; gardée en mémoire dans la session seulement, effacée au-delà,
      # au premier GET de la session et à la sortie du processus.
      REVEAL_REPLAY = 30
      COOKIE = "seuil_install"
      VIEWS = File.join(__dir__, "views")
      CSS = File.read(File.join(__dir__, "installer.css")).freeze
      CSP = "default-src 'none'; style-src 'self'; img-src 'self' data:; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"
      STEPS = %w[token database address tenant mail summary done].freeze

      attr_reader :token

      # store : ConfigStore ; check_class : DatabaseCheck (remplacé dans les specs) ; runner_class : Runner.
      def initialize(store:, token: SecureRandom.hex(32), check_class: DatabaseCheck, runner_class: Runner,
                     runner_options: {}, clock: -> { Time.now })
        @store = store
        @token = token
        @check_class = check_class
        @runner_class = runner_class
        @runner_options = runner_options
        @clock = clock
        @sessions = {}
        @pre_key = SecureRandom.bytes(32) # CSRF de l'écran du jeton, sans session côté serveur (revue de code i-m2)
        @failures = 0
        @locked_until = nil
        @runner = nil
        @owner = nil
        @mutex = Mutex.new
        @templates = {}
      end

      def call(env)
        request = Rack::Request.new(env)
        path = request.path_info
        return respond(503, "installation en attente\n", type: "text/plain") if path == "/up"
        return respond(200, CSS, type: "text/css") if path == "/install/installer.css"
        return redirect("/install") unless path.start_with?("/install")

        # Attribut Secure des cookies calculé PAR requête, sous le mutex qui sérialise les réponses à cookie (G5 FINAL L1) :
        # hors mutex, une requête concurrente (CSS, /up) le réécrivait entre-temps. Les réponses hors mutex n'en posent pas.
        @mutex.synchronize do
          @secure_request = request.ssl?
          dispatch(request, path)
        end
      rescue StandardError => e
        warn "[installer] erreur #{e.class}"
        respond(500, "erreur interne de l'assistant\n", type: "text/plain")
      end

      private

      # ---------------------------------------------------------------- routage

      def dispatch(request, path)
        session = session_for(request)
        @lang = lang_for(request, session)
        # Après le marqueur : seule la session qui a installé voit sa page de fin ; tout le reste est fermé.
        if @store.installed? && !(session && session[:sid] == @owner)
          return respond(404, "Not Found\n", type: "text/plain")
        end
        if session.nil? || !session[:authenticated]
          return token_step(request, session) if path == "/install" || path == "/install/token"

          return redirect("/install")
        end
        # Contrôle « installation interrompue » (connexion MySQL) APRÈS la session authentifiée : une requête sans jeton
        # ne déclenche aucune connexion (G5 FINAL L3a).
        return render_page("resume", 409, session) if !@store.installed? && @runner.nil? && interrupted?
        return respond(403, "CSRF\n", type: "text/plain") if request.post? && !csrf_ok?(request, session)

        session.delete(:revealed) unless request.post? # page des codes rejouable : effacée dès un GET de la session

        route(request, path, session)
      end

      def route(request, path, session)
        case path
        when "/install", "/install/token" then redirect(next_path(session))
        when "/install/database" then database_step(request, session)
        when "/install/database/wait" then database_wait_step(request, session)
        when "/install/address" then form_step(request, session, "address", "database", "tenant") { |p| Forms.address(p) }
        when "/install/tenant" then form_step(request, session, "tenant", "address", "mail") { |p| Forms.tenant(p) }
        when "/install/mail" then form_step(request, session, "mail", "tenant", "summary") { |p| Forms.mail(p) }
        when "/install/summary" then summary_step(session)
        when "/install/run" then run_step(request, session)
        when "/install/progress" then progress_step(session)
        # GET/HEAD : lecture seule ; POST (bouton « Afficher », CSRF) : page des codes (G5 FINAL L4) ; autre verbe : 404.
        when "/install/done" then request.get? || request.head? || request.post? ? done_step(request, session) : respond(404, "Not Found\n", type: "text/plain")
        else respond(404, "Not Found\n", type: "text/plain")
        end
      end

      def next_path(session)
        data = session[:data]
        return "/install/progress" if @runner && session[:sid] == @owner
        return "/install/database" unless data["database"]
        return "/install/address" unless data["address"]
        return "/install/tenant" unless data["tenant"]
        return "/install/mail" unless data["mail"]

        "/install/summary"
      end

      # ---------------------------------------------------------------- écran 1 : jeton

      # Avant le jeton, AUCUNE session n'est créée côté serveur (revue de code i-m2) : une pré-session sans état (nonce
      # dans le cookie, CSRF = HMAC du nonce) ; la vraie session naît au jeton valide et n'est jamais évincée.
      def token_step(request, session)
        session ||= pre_session(request)
        return render_page("token", 200, session, error: "locked") if locked?
        return render_page("token", 200, session) unless request.post?
        return respond(403, "CSRF\n", type: "text/plain") unless csrf_ok?(request, session)

        given = request.POST["token"].to_s.strip
        if given.bytesize == @token.bytesize && Rack::Utils.secure_compare(given, @token)
          return render_page("token", 503, session, error: "full") if @sessions.size >= MAX_SESSIONS

          @failures = 0
          session = new_session(session[:lang])
          warn "[installer] jeton accepté"
          return redirect("/install/database", session)
        end

        @failures += 1
        warn "[installer] jeton refusé (#{@failures}/#{MAX_FAILURES})"
        if @failures >= MAX_FAILURES
          @locked_until = @clock.call + LOCK_SECONDS
          @failures = 0
          # Le verrou suffit : aucune session n'est effacée, celle du propriétaire d'une installation en cours moins que
          # toute autre (sinon codes perdus ; G5 FINAL M1, Axionyx 10/12 11h26).
          warn "[installer] assistant bloqué 15 minutes après #{MAX_FAILURES} jetons faux"
          return render_page("token", 429, session, error: "locked")
        end
        render_page("token", 401, session, error: "wrong")
      end

      def locked?
        return false unless @locked_until
        return true if @clock.call < @locked_until

        @locked_until = nil
        false
      end

      # ---------------------------------------------------------------- écran 2 : base

      def database_step(request, session)
        generated = @store.values
        unless request.post?
          # Écran 2 redemandé (retour arrière) : abandon de l'attente, valeurs (mots de passe compris) purgées (revue de code 09h00).
          session.delete(:db_wait)
          values = session[:data]["database"] || { "mode" => "bundled", "name" => generated["SEUIL_DATABASE_NAME"].to_s,
                                                   "host" => "", "port" => "3306" }
          return render_page("database", 200, session, values: values, errors: {})
        end

        values, errors = Forms.database(request.POST, generated)
        # 2e envoi pendant une attente (autre onglet) : MÊMES valeurs et même action → ni nouvel essai ni minuterie remise à
        # zéro ; valeurs ou action CHANGÉES (port corrigé…) → l'attente est remplacée, essai aussitôt (revue de code 09h00).
        wait = session.delete(:db_wait)
        if wait && wait[:values] == values && wait[:action] == request.POST["action"]
          session[:db_wait] = wait
          return redirect("/install/database/wait", session)
        end
        return render_page("database", 422, session, values: values, errors: errors) if errors.any?

        verdict = @check_class.new(check_settings(values)).call
        warn "[installer] test de la base : #{verdict.status} #{verdict.code}".rstrip
        if retry_database?(verdict, values)
          # Valeurs (mots de passe compris) gardées dans la session CÔTÉ SERVEUR, jamais dans la page ni l'URL ; purgées
          # au succès comme au dépassement.
          now = @clock.call
          session[:db_wait] = { values: values, action: request.POST["action"], started: now, last: now, cause: verdict.cause_key }
          return redirect("/install/database/wait", session)
        end
        database_verdict(session, values, verdict, request.POST["action"])
      end

      # « Pas encore prêt » : codes réessayables de DatabaseCheck ; en plus, 2005 (hôte inconnu) en mode « bundled » seulement :
      # l'hôte « mysql » est imposé par compose et sort de son DNS le temps d'un redémarrage du conteneur ; en mode base
      # externe, 2005 reste un échec aussitôt (faute de frappe possible). Axionyx 10/12 10h04.
      def retry_database?(verdict, values)
        verdict.retry? || (verdict.status == :unreachable && verdict.code == 2005 && values["mode"] != "external")
      end

      def database_verdict(session, values, verdict, action)
        return render_page("database", 422, session, values: values, errors: {}, verdict: verdict) unless verdict.ok?
        return render_page("database", 200, session, values: values, errors: {}, verdict: verdict) if action == "test"

        session[:data]["database"] = values
        redirect("/install/address", session)
      end

      # Attente de MySQL : sans attente en cours, retour à l'écran 2 (aucun essai à vide). Un essai au plus par seconde et
      # par session (deux onglets ne doublent pas les essais) ; succès ou autre erreur : la suite exacte du clic ;
      # 30 s passées : écran 2 avec « attendez que MySQL soit prêt ».
      def database_wait_step(request, session)
        wait = session[:db_wait]
        return redirect("/install/database", session) unless wait && request.get?

        now = @clock.call
        if now - wait[:last] >= 1
          wait[:last] = now
          verdict = @check_class.new(check_settings(wait[:values]), timeout: DB_RETRY_TIMEOUT).call
          warn "[installer] test de la base (attente) : #{verdict.status} #{verdict.code}".rstrip
          unless retry_database?(verdict, wait[:values])
            session.delete(:db_wait)
            return database_verdict(session, wait[:values], verdict, wait[:action])
          end
          wait[:cause] = verdict.cause_key # dernière cause connue (clé de liste fermée), montrée si l'attente expire
        end
        if now - wait[:started] >= DB_WAIT_LIMIT
          session.delete(:db_wait)
          return render_page("database", 422, session, values: wait[:values], errors: {},
                                                       verdict: DatabaseCheck::Result.new(status: :not_ready, cause: wait[:cause]))
        end
        render_page("database_wait", 200, session, refresh: 1)
      end

      def check_settings(values)
        { host: values["host"], port: values["port"], name: values["name"], app_user: values["app_user"],
          app_password: values["app_password"], admin_user: values["admin_user"], admin_password: values["admin_password"],
          tls: values["mode"] == "external" ? values["tls"] : nil, ssl_ca: values["ssl_ca"] }
      end

      # ---------------------------------------------------------------- écrans 3 à 5

      def form_step(request, session, name, previous, following)
        return redirect("/install/#{previous}", session) unless session[:data][previous]
        return render_page(name, 200, session, values: session[:data][name] || defaults(name), errors: {}) unless request.post?

        values, errors = yield(request.POST)
        return render_page(name, 422, session, values: values, errors: errors) if errors.any?

        session[:data][name] = values
        redirect("/install/#{following}", session)
      end

      def defaults(name)
        case name
        when "mail" then { "port" => "587", "starttls" => true }
        when "address" then { "url" => "https://" }
        else {}
        end
      end

      # ---------------------------------------------------------------- écran 6 : récapitulatif et installation

      def summary_step(session)
        return redirect(next_path(session), session) unless complete?(session)

        render_page("summary", 200, session)
      end

      def complete?(session) = %w[database address tenant mail].all? { |key| session[:data][key] }

      def run_step(request, session)
        return redirect("/install", session) unless request.post? && complete?(session)
        return redirect("/install/progress", session) if @runner && !@runner.failed?

        data = session[:data]
        settings = Forms.settings(database: data["database"], address: data["address"], mail: data["mail"])
        check = check_settings(data["database"])
        @owner = session[:sid]
        @runner = @runner_class.new(store: @store, settings: settings, install: data["tenant"].transform_keys(&:to_sym),
                                    check: -> { @check_class.new(check).call }, lang: session[:lang], **@runner_options)
        @runner.start
        warn "[installer] installation lancée"
        redirect("/install/progress", session)
      end

      def progress_step(session)
        return redirect("/install", session) unless @runner && session[:sid] == @owner
        # Fin : heure de fin notée (borne DONE_TTL), puis la page de fin (bouton « Afficher ») ; rien n'est pris ici (G5 FINAL L4).
        if @runner.done?
          @finished_at ||= @clock.call
          return redirect("/install/done", session)
        end

        status = @runner.failed? ? 500 : 200
        render_page("progress", status, session, runner: @runner, refresh: !@runner.failed?)
      end

      # ---------------------------------------------------------------- écran 7 : fin

      # DERNIÈRE page de l'assistant : la porte de web relaie jusqu'à ce que
      # migrate ait posé /config/migrated ET que cette page ait été rendue en entier une fois (codes-shown), au plus
      # DONE_TTL ; puis Rails tient le port ; aucun envoi ne revient donc ici.
      # La page donne elle-même l'adresse exacte et l'avertissement « Blocked hosts », et « Ouvrir Arc Seuil » va droit à
      # l'application : formulaire GET, case required, sans script ; la CSP n'ouvre form-action qu'à l'adresse saisie.
      # Secrets gardés DONE_TTL au plus (revue de code i-m3) ; server.rb arrête l'assistant au même terme.
      def done_step(request, session)
        return redirect("/install", session) unless @runner && session[:sid] == @owner
        # Installation pas finie (lien de la porte suivi trop tôt) : page de suivi « en cours », qui se recharge ; jamais
        # « déjà affichées » (Axionyx 10h27 (2)).
        return redirect("/install/progress", session) unless @runner.done?

        # Borne DONE_TTL comptée depuis la 1re fois que l'assistant voit la fin (suivi ou page de fin) : au-delà, secrets
        # abandonnés (session et runner) ; server.rb arrête l'assistant au même terme.
        @finished_at ||= @clock.call
        if @clock.call - @finished_at > DONE_TTL
          session.delete(:secrets)
          @runner.take_secrets!
        end
        # GET et HEAD n'ont AUCUN effet sur les secrets (G5 FINAL L4 : un préchargement ou un aperçu de lien les
        # consommait) : secrets encore là → bouton « Afficher les informations de l'administrateur » (POST + CSRF) ;
        # sinon la page de fin dit « déjà affichées » ou « plus disponibles ».
        if !request.post? && (session[:secrets] || @runner.secrets)
          return render_page("done_reveal", 200, session, reveal: SecureRandom.hex(16))
        end

        # Double clic : même session, même jeton CSRF, MÊME formulaire (identifiant tiré à chaque affichage du bouton : un
        # 2e onglet a le sien), moins de 30 s → la MÊME page (codes compris) ; sinon « déjà affichées ».
        replay = session[:revealed]
        form_id = request.POST["reveal"].to_s
        if request.post? && replay && form_id.match?(/\A\h{32}\z/) && Rack::Utils.secure_compare(form_id, replay[:form]) &&
           Rack::Utils.secure_compare(request.POST["csrf"].to_s, replay[:csrf])
          return [ replay[:response][0], replay[:response][1].dup, [ replay[:response][2].dup ] ]
        end

        # POST (CSRF vérifié par dispatch, propriétaire seul) : les secrets passent du runner à la session, puis la
        # séquence ci-dessous. Un POST rejoué après l'affichage (au-delà de 30 s, autre session) : « déjà affichées ».
        collect_secrets!(session) if request.post?
        url = session[:data]["address"]["url"]
        tenant = session[:data]["tenant"]
        # Nom saisi repris dans la commande de secours s'il passe tel quel entre guillemets shell et arguments rake.
        name = tenant["admin_name"].to_s
        # « Une seule fois » vrai : au 1er rendu complet (GET), les secrets ne sont plus gardés par
        # l'assistant (plus atteignables, pas effacés : Ruby ne remet pas les octets à zéro) ; un rechargement ou un retour
        # ne les montre plus. HEAD (sans corps) ne les consomme pas.
        # Ordre (Axionyx 08h33, mineur revue de code (c)) : page rendue EN CHAÎNE d'abord, PUIS marqueur codes-shown (la porte peut
        # céder la place à Arc Seuil), PUIS purge, PUIS envoi. Erreur de rendu : ni marqueur ni purge (500 journalisé par
        # call, codes gardés). Marqueur non écrit : secrets gardés (jamais purgés sans marqueur), page envoyée.
        secrets = session[:secrets]
        # Sans secrets : « déjà affichées » SEULEMENT si codes-shown existe (autre onglet, rechargement) ; sinon ils ne sont
        # plus disponibles (DONE_TTL passé) et la page le dit, commande de secours à l'appui (Axionyx 10h27 (3)).
        shown = secrets.nil? && File.exist?(@store.codes_shown_path)
        response = render_page("done", 200, session, csp: CSP.sub("form-action 'self'", "form-action #{url}"), final: true,
                               secrets: secrets, shown: shown, url: url, login: tenant["login"],
                               admin_name: name.match?(/\A[^"$`\\,\[\]!]+\z/) ? name : nil)
        if secrets
          begin
            @store.mark_codes_shown!
            session.delete(:secrets)
            body = +""
            response[2].each { |part| body << part }
            response = [ response[0], response[1], [ body ] ]
            session[:revealed] = { at: @clock.call, csrf: request.POST["csrf"].to_s, form: request.POST["reveal"].to_s,
                                   response: [ response[0], response[1].dup, body.dup ] }
          rescue SystemCallError => e
            warn "[installer] marqueur codes-shown non écrit : #{e.class}"
          end
        end
        response
      end

      # Installation finie, session propriétaire seulement (les deux appelants le vérifient) : les secrets passent du
      # runner à la session (une fois : take_secrets! les retire du runner), avec l'heure de fin (borne DONE_TTL).
      def collect_secrets!(session)
        session[:secrets] ||= @runner.take_secrets!
        session[:done_at] ||= @clock.call
      end

      # ---------------------------------------------------------------- installation interrompue

      # Base non vide sans marqueur (coupure pendant l'étape 6, volume seuil_config perdu) : jamais d'écrasement.
      # Contrôlé sur la base de seuil.env (MySQL fourni) ; une base existante est contrôlée par l'écran 2 et l'étape 6.
      def interrupted?
        now = @clock.call
        return @interrupted if @interrupted_at && now - @interrupted_at < 10

        values = @store.values
        verdict = if values["DB_HOST"].to_s.empty? || values["SEUIL_DATABASE_ADMIN_PASSWORD"].to_s.empty?
          nil
        else
          @check_class.new({ host: values["DB_HOST"], port: values["DB_PORT"], name: values["SEUIL_DATABASE_NAME"],
                             app_user: values["SEUIL_DATABASE_USER"], app_password: values["SEUIL_DATABASE_PASSWORD"],
                             admin_user: values["SEUIL_DATABASE_ADMIN_USER"], admin_password: values["SEUIL_DATABASE_ADMIN_PASSWORD"] }).call
        end
        @interrupted_at = now
        @interrupted = verdict&.status == :not_empty
      rescue StandardError
        @interrupted = false
      end

      # ---------------------------------------------------------------- sessions et CSRF

      MAX_SESSIONS = 20
      SESSION_IDLE = 30 * 60
      LANG_COOKIE = "seuil_install_lang" # choix de langue avant le jeton (aucune session côté serveur)

      # Session authentifiée (après le jeton) : identifiant neuf (pas de fixation), jamais évincée.
      def new_session(lang)
        sid = SecureRandom.hex(32)
        @sessions[sid] = { sid: sid, csrf: SecureRandom.hex(32), data: {}, authenticated: true, lang: lang, seen_at: @clock.call }
      end

      def pre_session(request)
        nonce = request.cookies[COOKIE].to_s
        nonce = SecureRandom.hex(32) unless nonce.match?(/\A\h{64}\z/)
        lang = [ request.params["lang"].to_s, request.cookies[LANG_COOKIE].to_s ].find { |code| LANGS.include?(code) } || "fr"
        { sid: nonce, csrf: OpenSSL::HMAC.hexdigest("SHA256", @pre_key, nonce), data: {}, authenticated: false, pre: true,
          lang: lang }
      end

      # Revue de code i-m9 : une session authentifiée expire après 30 min sans requête et libère sa place ; jamais celle qui
      # a lancé l'installation (page de suivi, puis page de fin, bornée par DONE_TTL).
      def session_for(request)
        now = @clock.call
        @sessions.delete_if { |sid, s| sid != @owner && now - s[:seen_at] > SESSION_IDLE }
        @sessions.each_value { |s| s.delete(:revealed) if s[:revealed] && now - s[:revealed][:at] > REVEAL_REPLAY }
        sid = request.cookies[COOKIE].to_s
        session = sid.match?(/\A\h{64}\z/) ? @sessions[sid] : nil
        session[:seen_at] = now if session
        session
      end

      def csrf_ok?(request, session)
        given = request.POST["csrf"].to_s
        given.bytesize == session[:csrf].bytesize && Rack::Utils.secure_compare(given, session[:csrf])
      end

      def lang_for(request, session)
        wanted = request.params["lang"].to_s
        session[:lang] = wanted if session && LANGS.include?(wanted)
        session&.dig(:lang) || [ wanted, request.cookies[LANG_COOKIE].to_s ].find { |code| LANGS.include?(code) } || "fr"
      end

      # ---------------------------------------------------------------- rendu

      def t(key, **vars)
        text = key.split(".").reduce(LOCALES.fetch(@lang)) { |node, part| node.fetch(part) }
        vars.reduce(text) { |out, (name, value)| out.gsub("%{#{name}}", value.to_s) }
      end

      def h(value) = ERB::Util.html_escape(value.to_s)

      # Libellé d'un choix de chiffrement sans sa précision entre parenthèses (« Exiger (par défaut) » → « Exiger ») : le
      # message « insecure » cite les choix par leurs libellés de l'écran, jamais par une copie.
      def tls_choice(mode) = t("database.tls_#{mode}").sub(/\s*\([^)]*\)\z/, "")

      def template(name)
        @templates[name] ||= ERB.new(File.read(File.join(VIEWS, "#{name}.html.erb")), trim_mode: "-")
      end

      # Variables de rendu remises à nil après CHAQUE page, même en erreur (mineur G5 revue de code 07h35, Axionyx 08h36) : la page
      # des codes (mot de passe, QR, codes de secours) ne survit pas dans l'assistant au-delà de sa réponse.
      def render_page(name, status, session = nil, csp: CSP, **locals)
        @session = session
        @locals = locals
        @content = template(name).result(binding)
        respond(status, template("layout").result(binding), session: session, csp: csp)
      ensure
        @session = @locals = @content = nil
      end

      def local(name) = @locals[name]

      def csrf_field = %(<input type="hidden" name="csrf" value="#{h(@session[:csrf])}">)

      def value(name) = h((local(:values) || {})[name])

      # Champ texte avec libellé, erreur liée (aria-describedby) et attributs propres.
      def field(name, label, type: "text", autocomplete: "off", required: true, help: nil)
        error = (local(:errors) || {})[name]
        id = "f-#{name}"
        described = [ (error ? "#{id}-err" : nil), (help ? "#{id}-help" : nil) ].compact.join(" ")
        val = type == "password" ? "" : value(name)
        +%(<div class="field#{' field--error' if error}"><label for="#{id}">#{h(label)}</label>) <<
          %(<input id="#{id}" name="#{name}" type="#{type}" value="#{val}" autocomplete="#{autocomplete}") <<
          %(#{' required' if required}#{%( aria-describedby="#{described}") unless described.empty?}#{' aria-invalid="true"' if error}>) <<
          (help ? %(<p class="help" id="#{id}-help">#{h(help)}</p>) : "") <<
          (error ? %(<p class="error" id="#{id}-err">#{h(t("field_errors.#{error}"))}</p>) : "") << "</div>"
      end

      def step_number(name) = STEPS.index(name).to_i + 1

      def qr_svg(uri)
        require "rqrcode"
        RQRCode::QRCode.new(uri).as_svg(module_size: 5, standalone: true, use_path: true, viewbox: true,
                                         svg_attributes: { "role" => "img", "aria-label" => "TOTP" })
      end

      def respond(status, body, type: "text/html; charset=utf-8", session: nil, location: nil, csp: CSP)
        headers = { "content-type" => type, "cache-control" => "no-store", "content-security-policy" => csp,
                    "x-frame-options" => "DENY", "x-content-type-options" => "nosniff", "referrer-policy" => "no-referrer",
                    "permissions-policy" => Headers::PERMISSIONS_POLICY }
        headers["location"] = location if location
        response = Rack::Response.new([ body ], status, headers)
        if session
          response.set_cookie(COOKIE, value: session[:sid], path: "/install", httponly: true, same_site: :strict,
                                      secure: @secure_request)
          response.set_cookie(LANG_COOKIE, value: session[:lang], path: "/install", httponly: true, same_site: :strict,
                                           secure: @secure_request)
        end
        response.finish
      end

      def redirect(location, session = nil) = respond(303, "", session: session, location: location)
    end
  end
end
