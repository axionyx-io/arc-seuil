# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "cgi"
require "fileutils"
require "rack/test"
require_relative "../../../../lib/seuil/installer/app"

# Exigences couvertes : V2-21, V2-22 (assistant d'installation « comme WordPress » : jeton dans les journaux,
# écrans base / adresse / entité et administrateur / messagerie, installation, secrets de l'administrateur affichés une
# fois ; verrouillage : marqueur, base non vide, une installation à la fois), SECU-05, SECU-09 (CSP sans script ni
# style en ligne).
RSpec.describe Seuil::Installer::App do
  include Rack::Test::Methods

  let(:store) { Seuil::Installer::ConfigStore.new(Dir.mktmpdir).tap(&:generate!) }
  let(:now) { [ Time.utc(2026, 12, 9, 20) ] }
  let(:verdicts) { Hash.new(:ok) }
  let(:checked) { [] }
  let(:secrets) { { "login" => "admin.local", "password" => "Mot2PasseGénéré123456", "totp_uri" => "otpauth://totp/Arc%20Seuil:admin.local?secret=JBSWY3DPEHPK3PXP",
                    "recovery_codes" => %w[aaaa-1111 bbbb-2222] } }
  # DatabaseCheck remplacé : le statut dépend du nom de base demandé (« seuil_pleine » = base non vide).
  let(:check_class) do
    verdicts = self.verdicts
    checked = self.checked
    Class.new do
      define_method(:initialize) { |settings, **| @settings = settings.transform_keys(&:to_sym) }
      define_method(:call) do
        checked << @settings
        verdict = verdicts[@settings[:name]] # statut, ou résultat complet (cause connue, lot du 11/12 item 9)
        verdict.is_a?(Seuil::Installer::DatabaseCheck::Result) ? verdict : Seuil::Installer::DatabaseCheck::Result.new(status: verdict, account: :app)
      end
    end
  end
  # Runner réel (configuration et marqueur réels), commandes Rails simulées.
  let(:command) do
    secrets = self.secrets
    lambda do |_env, _argv, io|
      io&.write(JSON.generate(secrets))
      true
    end
  end
  let(:installer) do
    described_class.new(store: store, token: "t" * 64, check_class: check_class, runner_options: { command: command },
                        clock: -> { now.first })
  end

  after { FileUtils.remove_entry(store.dir) }





  def app = installer

  def csrf = last_response.body[/name="csrf" value="(\h{64})"/, 1]

  def page!(path)
    get path
    follow_redirect! while last_response.redirect?
    last_response
  end

  def post_form(path, params = {})
    post path, params.merge("csrf" => csrf)
    follow_redirect! while last_response.redirect?
    last_response
  end

  def authenticate!
    page!("/install")
    post_form("/install/token", "token" => "t" * 64)
  end

  def fill_all!(mail: { "skip" => "1" }, url: "https://Accueil.Exemple.ch/", admin_name: "Dupont, Claire")
    authenticate!
    post_form("/install/database", "mode" => "bundled", "name" => "seuil_production", "action" => "next")
    post_form("/install/address", "url" => url)
    post_form("/install/tenant", "tenant_name" => "Acme SA", "slug" => "acme", "login" => "admin.local", "admin_name" => admin_name)
    post_form("/install/mail", mail)
  end

  def wait_install!
    post_form("/install/run")
    installer.instance_variable_get(:@runner).join
    page!("/install/progress") # page de fin : bouton « Afficher » (G5 FINAL L4)
    reveal!
  end

  # Bouton « Afficher les informations de l'administrateur » : POST + CSRF du propriétaire.
  def reveal!
    post "/install/done", "csrf" => installer.instance_variable_get(:@sessions).values.first[:csrf]
    follow_redirect! while last_response.redirect?
    last_response
  end

  it "exige le jeton : toute page renvoie au premier écran, qui ne l'affiche jamais" do
    expect(page!("/install/database").body).to include('name="token"')
    expect(last_request.path).to eq("/install")
    expect(last_response.body).not_to include("t" * 64)
    expect(page!("/").body).to include('name="token"')
  end

  it "refuse un jeton faux, puis bloque 15 minutes après 10 essais, même avec le bon jeton" do
    page!("/install")
    post "/install/token", "token" => "faux", "csrf" => csrf
    expect([ last_response.status, last_response.body ]).to match([ 401, include("Jeton incorrect.") ])
    9.times { post "/install/token", "token" => "x" * 64, "csrf" => csrf }
    expect(last_response.status).to eq(429)
    page!("/install")
    post "/install/token", "token" => "t" * 64, "csrf" => csrf
    expect(last_response.body).to include("bloqué 15 minutes")
    expect(page!("/install/database").body).not_to include("Base de données")
    now[0] += 15 * 60 + 1
    authenticate!
    expect(last_response.body).to include("Base de données")
  end

  # G5 FINAL L1 : l'attribut Secure venait d'un état d'instance posé HORS du mutex ; une requête http concurrente (feuille
  # de style) le réécrivait pendant qu'une requête https attendait le mutex : cookie sans Secure en https.
  it "cookie de la requête https : Secure, même si une requête http passe pendant qu'elle attend le mutex" do
    lock = installer.instance_variable_get(:@mutex)
    lock.lock
    https = Thread.new { Rack::MockRequest.new(installer).get("/install", "HTTPS" => "on") }
    Thread.pass until https.status == "sleep"
    Rack::MockRequest.new(installer).get("/install/installer.css") # http, hors mutex
    lock.unlock
    cookie = https.value.headers["set-cookie"].to_s
    expect([ cookie.empty?, cookie.match?(/;\s*secure/i) ]).to eq([ false, true ])
  end

  it "refuse un envoi sans jeton CSRF, jeton d'installation compris" do
    page!("/install")
    post "/install/token", "token" => "t" * 64
    expect(last_response.status).to eq(403)
    authenticate!
    post "/install/database", "mode" => "bundled", "name" => "seuil_production"
    expect(last_response.status).to eq(403)
  end

  it "change d'identifiant de session à l'authentification (fixation de session)" do
    page!("/install")
    before = rack_mock_session.cookie_jar["seuil_install"]
    post_form("/install/token", "token" => "t" * 64)
    expect(rack_mock_session.cookie_jar["seuil_install"]).not_to eq(before)
  end

  # Revue de code du 09/12 19h41, i-m2 : aucune session côté serveur avant un jeton valide ; une session authentifiée
  # n'est jamais évincée (le plafond refuse une 21e, il n'en chasse aucune).
  it "ne crée aucune session avant le jeton, et n'évince jamais une session authentifiée" do
    authenticate!
    owner = rack_mock_session.cookie_jar["seuil_install"]
    sessions = installer.instance_variable_get(:@sessions)
    expect(sessions.keys).to eq([ owner ])
    25.times { Rack::MockRequest.new(installer).get("/install") }
    expect(sessions.keys).to eq([ owner ])
    19.times do
      browser = Rack::MockSession.new(installer)
      Rack::Test::Session.new(browser).tap do |other|
        other.get("/install")
        other.post("/install/token", "token" => "t" * 64, "csrf" => other.last_response.body[/name="csrf" value="(\h{64})"/, 1])
      end
    end
    expect(sessions.size).to eq(20)
    late = Rack::Test::Session.new(Rack::MockSession.new(installer))
    late.get("/install")
    late.post("/install/token", "token" => "t" * 64, "csrf" => late.last_response.body[/name="csrf" value="(\h{64})"/, 1])
    expect([ late.last_response.status, sessions.size, sessions.key?(owner) ]).to eq([ 503, 20, true ])
    expect(page!("/install/database").status).to eq(200) # la session de l'installateur vit toujours
  end

  # Revue de code i-m9 : une session authentifiée inactive 30 min expire et libère sa place.
  it "expire une session authentifiée après 30 minutes sans activité, et libère sa place" do
    authenticate!
    sessions = installer.instance_variable_get(:@sessions)
    expect(sessions.size).to eq(1)
    now[0] += 29 * 60
    expect(page!("/install/database").status).to eq(200) # activité : la session vit
    now[0] += 30 * 60 + 1
    expect(page!("/install/database").body).to include('name="token"') # expirée : retour au jeton
    expect(sessions).to be_empty
  end

  it "pose des en-têtes stricts : no-store, CSP sans script ni style en ligne, cadres refusés, cookie HttpOnly SameSite=Strict" do
    get "/install"
    expect(last_response.headers).to include("cache-control" => "no-store", "x-frame-options" => "DENY")
    expect(last_response.headers["content-security-policy"]).to include("default-src 'none'", "style-src 'self'", "frame-ancestors 'none'")
    expect(last_response.headers["content-security-policy"]).not_to include("unsafe-inline")
    Array(last_response.headers["set-cookie"]).each do |cookie|
      expect(cookie.downcase).to include("httponly", "samesite=strict", "path=/install")
    end
    expect(last_response.body).not_to match(/<script|style=/i)
  end

  it "teste la base fournie avec les comptes générés, jamais affichés, et dit le résultat classé" do
    authenticate!
    generated = store.values
    expect(last_response.body).not_to include(generated["SEUIL_DATABASE_PASSWORD"], generated["SEUIL_DATABASE_ADMIN_PASSWORD"])
    post_form("/install/database", "mode" => "bundled", "name" => "seuil_production", "action" => "test")
    expect(last_response.body).to include("Connexion réussie")
    expect(checked.last).to include(host: "mysql", app_user: "seuil", admin_user: "seuil_admin",
                                    app_password: generated["SEUIL_DATABASE_PASSWORD"])
    expect(last_response.body).not_to include(generated["SEUIL_DATABASE_PASSWORD"])
    verdicts["seuil_pleine"] = :not_empty
    post_form("/install/database", "mode" => "bundled", "name" => "seuil_pleine", "action" => "next")
    expect([ last_response.status, last_response.body ]).to match([ 422, include("Base déjà utilisée") ])
    verdicts["seuil_ddl"] = :app_ddl
    post_form("/install/database", "mode" => "bundled", "name" => "seuil_ddl", "action" => "next")
    expect(last_response.body).to include("droits de structure")
  end

  it "valide un serveur existant sans jamais renvoyer les mots de passe saisis" do
    authenticate!
    post_form("/install/database", "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "70000",
                                   "app_user" => "app", "app_password" => "secret-app-saisi", "admin_user" => "app", "admin_password" => "x")
    expect(last_response.status).to eq(422)
    expect(last_response.body).to include("Port entre 1 et 65535.", "Les deux comptes doivent être différents.")
    expect(last_response.body).not_to include("secret-app-saisi")
    post_form("/install/database", "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3307",
                                   "app_user" => "app", "app_password" => "a" * 40, "admin_user" => "mig", "admin_password" => "m" * 40, "action" => "next")
    expect(last_request.path).to eq("/install/address")
    expect(checked.last).to include(host: "db.exemple.ch", port: "3307", app_user: "app", admin_user: "mig")
  end

  it "écran 2 : mot de passe de base de 257 octets refusé avec le message affiché ; 256 octets acceptés" do
    authenticate!
    base = { "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3307", "app_user" => "app", "admin_user" => "mig",
             "admin_password" => "m" * 40, "action" => "next" }
    post_form("/install/database", base.merge("app_password" => "#{'é' * 128}a"))
    expect(last_response.status).to eq(422)
    expect(last_response.body).to include("Sur une ligne, 200 caractères et 256 octets (UTF-8) au plus : les caractères accentués et les emoji occupent plusieurs octets.")
    post_form("/install/database", base.merge("app_password" => "é" * 128))
    expect(last_request.path).to eq("/install/address")
  end

  it "valide l'adresse, l'entité et la messagerie, champ par champ" do
    authenticate!
    post_form("/install/database", "mode" => "bundled", "name" => "seuil_production", "action" => "next")
    post_form("/install/address", "url" => "https://accueil.exemple.ch/chemin")
    expect(last_response.body).to include("sans chemin")
    post_form("/install/address", "url" => "http://192.168.1.10:8080")
    post_form("/install/tenant", "tenant_name" => "", "slug" => "Acme SA", "login" => "x", "admin_name" => "B")
    expect(last_response.body).to include("Champ obligatoire.", "Minuscules, chiffres et tirets", "(2 à 63)")
    post_form("/install/tenant", "tenant_name" => "Acme SA", "slug" => "acme", "login" => "admin.local", "admin_name" => "B")
    post_form("/install/mail", "host" => "smtp.exemple.ch", "port" => "0", "password" => "court", "from" => "pas-une-adresse")
    expect(last_response.body).to include("Port entre 1 et 65535.", "Adresse e-mail invalide.")
    expect(last_response.body).not_to include("Sur une ligne") # mot de passe court du relais accepté (arbitrage 19:25Z)
    # Relais SMTP (revue de code 13h20 (C)) : la borne de 256 octets ne vaut QUE pour les comptes MySQL ; 150 « é » (300 octets) acceptés.
    post_form("/install/mail", "host" => "smtp.exemple.ch", "port" => "0", "password" => "é" * 150, "from" => "pas-une-adresse")
    expect(last_response.body).not_to include("Sur une ligne", "256 octets")
    post_form("/install/mail", "host" => "smtp.exemple.ch", "port" => "587", "user" => "seuil", "password" => "s" * 32,
                               "starttls" => "1", "from" => "accueil@exemple.ch")
    expect(last_request.path).to eq("/install/summary")
    expect(last_response.body).to include("http://192.168.1.10:8080", "Acme SA (acme)", "smtp.exemple.ch:587")
    expect(last_response.body).not_to include("s" * 32)
  end

  # Jeton CSRF de la session qui a installé : la page des codes n'a plus de formulaire vers l'assistant.
  def owner_csrf = installer.instance_variable_get(:@sessions).values.first[:csrf]

  it "installe : configuration écrite, marqueur posé, secrets de l'administrateur affichés sur la dernière page" do
    fill_all!
    generated = store.values
    wait_install!
    expect(last_request.path).to eq("/install/done")
    body = last_response.body
    expect(body).to include("admin.local", secrets["password"], "aaaa-1111", "<svg")
    expect(body).not_to match(/<script|style=/i)
    expect(store).to be_installed
    expect(store.values).to include("SEUIL_HOST" => "accueil.exemple.ch", "SEUIL_APP_URL" => "https://accueil.exemple.ch",
                                    "SEUIL_ASSUME_SSL" => "true", "SEUIL_FORCE_SSL" => "true", "SEUIL_MESSAGING_ADAPTER" => "none",
                                    "SEUIL_DIRECTORY_ADAPTER" => "none", "SEUIL_DATABASE_NAME" => "seuil_production",
                                    "SECRET_KEY_BASE" => generated["SECRET_KEY_BASE"])
    expect(store.values.values).not_to include("fake")
  end

  # Installation : la porte de web cesse de relayer dès /config/migrated, donc la page des
  # codes n'envoie RIEN vers l'assistant. Le seul POST est le bouton « Afficher » d'AVANT (G5 FINAL L4) ; rejoué après
  # l'affichage, il ne rend que « déjà affichées ».
  it "page des codes : aucun formulaire ni lien vers l'assistant ; POST rejoué = « déjà affichées » ; autres verbes 404" do
    fill_all!
    wait_install!
    body = last_response.body
    expect(body).not_to match(%r{action="/install|href="\?lang=|name="csrf"})
    post "/install/done", "csrf" => owner_csrf
    expect([ last_response.status, last_response.body.include?(secrets["password"]), last_response.body.include?("ont déjà été affichées") ])
      .to eq([ 200, false, true ])
    statuses = %w[GET HEAD PUT PATCH DELETE].map { |verb| custom_request(verb, "/install/done", "csrf" => owner_csrf).status }
    expect(statuses).to eq([ 200, 200, 404, 404, 404 ])
    expect(Dir.children(Seuil::Installer::App::VIEWS)).not_to include("finished.html.erb")
  end

  # Installations d'essai (Axionyx 22:56Z, constat b, puis 04:58Z) : la page des codes donne ELLE-MÊME l'adresse exacte
  # et l'avertissement « Blocked hosts » ; « Ouvrir Arc Seuil » = formulaire GET vers l'application, case required.
  it "page des codes : adresse exacte, avertissement, formulaire GET vers l'application, case required, CSP ouverte à elle seule" do
    fill_all!
    wait_install!
    body = last_response.body
    expect(body).to include('<form method="get" action="https://accueil.exemple.ch/app">',
                            '<input type="checkbox" id="f-confirm" required>', "<code>https://accueil.exemple.ch/app</code>",
                            "Ouvrez exactement cette adresse", "même 127.0.0.1, localhost ou l&#39;adresse IP du serveur",
                            "Arc Seuil ne répond que pour accueil.exemple.ch", "Blocked hosts",
                            "affichées qu&#39;une seule fois", "Ne rechargez pas cette page",
                            "la page « Arc Seuil démarre… » s&#39;affiche et se recharge seule.")
    # Bascule sans refus de connexion (Thruster devant, sonde à 0 HORS) : plus d'invitation à recharger.
    expect(body).not_to include("erreur de connexion", "rechargez la page.")
    expect(body.index("Ouvrez exactement")).to be < body.index("<form method=\"get\"")
    expect(last_response.headers["content-security-policy"]).to include("form-action https://accueil.exemple.ch;")
    expect(last_response.headers["content-security-policy"]).not_to include("'unsafe-inline'", "script-src")
    texts = %w[fr de en].map { |code| described_class::LOCALES.fetch(code).fetch("done") }
    expect(texts.map { |text| [ text["blocked"].scan("%{host}").size, text["blocked"].include?("127.0.0.1") ] }).to all(eq([ 1, true ]))
    expect(texts.map { |text| [ text["blocked_local"].scan("%{host}").size, text["blocked_local"].match?(/127\.0\.0\.1|localhost/) ] })
      .to all(eq([ 1, false ]))
    expect(described_class::LOCALES.values.map { |locale| locale.key?("finished") }).to all(be(false))
  end

  # Codes perdus : aucun écran ne les refait (comptes locaux exclus de two_factor_resets) ; seuil:rescue_account, oui.
  it "page des codes : commande de secours avec l'identifiant ; nom à virgule non repris (argument rake)" do
    fill_all!
    wait_install!
    expect(last_response.body).to include("aucun écran d&#39;Arc Seuil ne les régénère",
                                          %(exec web bin/rails "seuil:rescue_account[admin.local,Nom]"))
  end

  # Revue de code 00h05 : adresse saisie elle-même locale (essai en réseau local) : pas de « même 127.0.0.1, localhost ».
  it "page des codes d'une adresse locale : avertissement sans contradiction" do
    fill_all!(url: "http://127.0.0.1:8080", admin_name: "Claire Dupont")
    wait_install!
    body = last_response.body
    expect(body).to include("seuil:rescue_account[admin.local,Claire Dupont]") # nom sans caractère spécial : repris
    expect(body).to include('action="http://127.0.0.1:8080/app"', "Arc Seuil ne répond que pour 127.0.0.1", "même une autre adresse du même serveur")
    expect(body).not_to include("localhost")
    expect(last_response.headers["content-security-policy"]).to include("form-action http://127.0.0.1:8080;")
  end

  # Cause d'un échec à l'écran (Axionyx 12h32, (i) seule) : statut connu du contrôle repris, sous « L'étape … a échoué »
  # (dont le message des journaux reste inchangé) ; une commande en échec garde EXACTEMENT le message actuel.
  it "étape base en échec : cause connue du contrôle repris affichée ; commande en échec : message actuel seul" do
    fill_all!
    verdicts["seuil_production"] = :not_empty
    post_form("/install/run")
    installer.instance_variable_get(:@runner).join
    known = page!("/install/progress").body
    expect(known).to include("L&#39;étape « Bases de données et schéma » a échoué. Les détails sont dans les journaux",
                             "Base déjà utilisée : elle contient des tables.")
    # « Réessayer » (revue de code 11h42) : NOUVEAU Runner, qui échoue cette fois par une COMMANDE : l'ancienne cause disparaît.
    first = installer.instance_variable_get(:@runner)
    verdicts["seuil_production"] = :ok
    allow(command).to receive(:call).and_return(false)
    expect(known).to include("Réessayer")
    post_form("/install/run") # bouton « Réessayer » de la page de suivi (son jeton CSRF)
    retried = installer.instance_variable_get(:@runner)
    retried.join
    plain = page!("/install/progress").body
    expect([ retried.equal?(first), retried.failed_step, retried.failure_cause ]).to eq([ false, :database, nil ])
    expect(plain).to include("Les détails sont dans les journaux")
    expect([ plain.scan('class="alert"').size, plain.include?("Base déjà utilisée") ]).to eq([ 1, false ])
  end

  # Lot du 11/12, item 9 : la cause CONNUE du contrôle repris suit le statut sur la page de suivi ; jamais le texte du serveur.
  it "étape base en échec : cause connue (délai dépassé) affichée après le statut, sans texte du serveur" do
    fill_all!
    verdicts["seuil_production"] = Seuil::Installer::DatabaseCheck::Result.new(status: :unreachable, code: 2002, cause: "timeout",
                                                                              detail: "MySQL 2002")
    post_form("/install/run")
    installer.instance_variable_get(:@runner).join
    body = CGI.unescapeHTML(page!("/install/progress").body)
    expect(body).to include("Serveur injoignable (hôte, port, réseau ou délai de 5 secondes). Cause : le serveur ne répond pas (délai dépassé")
    expect(body).not_to include("MySQL 2002")
  end

  # Axionyx 10/12 06h26 : « une seule fois » vrai. Le 1er rendu complet montre tout ; un rechargement (ou le retour
  # d'un 303) ne montre plus aucun secret, seulement « déjà affichées » et la commande de secours.
  it "page des codes rechargée : plus aucun secret, « déjà affichées » et commande de secours ; GET et HEAD ne consomment rien" do
    fill_all!
    post_form("/install/run")
    installer.instance_variable_get(:@runner).join
    get "/install/progress"
    head "/install/done"
    button = page!("/install/done").body # GET : bouton seulement (G5 FINAL L4)
    expect([ button.include?(secrets["password"]), button.include?("Afficher les informations de l&#39;administrateur"),
             File.exist?(store.codes_shown_path) ]).to eq([ false, true, false ])
    first = reveal!.body
    expect(first).to include(secrets["password"], "aaaa-1111", secrets["totp_uri"].sub("&", "&amp;"), "f-confirm")
    second = reveal!.body # POST rejoué (rechargement) : jamais une 2e fois
    expect([ secrets["password"], "aaaa-1111", "otpauth://", "<svg", "f-confirm" ].map { |text| second.include?(text) }).to all(be(false))
    expect(second).to include("ont déjà été affichées", "aucun écran d&#39;Arc Seuil ne les régénère",
                              %(seuil:rescue_account[admin.local,Nom]), 'action="https://accueil.exemple.ch/app"')
  end

  # Axionyx 08h28/08h29 : la porte ne cède la place qu'après le 1er rendu COMPLET de la page des codes (codes-shown) ;
  # ni la page de suivi (qui reprend les secrets du runner), ni HEAD ne le posent ; s'il ne s'écrit pas, rien n'est purgé.
  it "pose codes-shown au 1er rendu complet seulement ; écriture impossible : secrets gardés, erreur au journal" do
    fill_all!
    post_form("/install/run")
    installer.instance_variable_get(:@runner).join
    get "/install/progress"
    head "/install/done"
    expect([ store.installed?, File.exist?(store.codes_shown_path) ]).to eq([ true, false ])
    allow(store).to receive(:mark_codes_shown!).and_raise(Errno::EROFS)
    expect { reveal! }.to output(/marqueur codes-shown non écrit : Errno::EROFS/).to_stderr
    expect([ File.exist?(store.codes_shown_path), reveal!.body.include?(secrets["password"]) ]).to eq([ false, true ])
    allow(store).to receive(:mark_codes_shown!).and_call_original
    expect(reveal!.body).to include(secrets["password"])
    expect([ File.exist?(store.codes_shown_path), reveal!.body.include?(secrets["password"]) ]).to eq([ true, false ])
  end

  # Axionyx 08h33 (mineur revue de code (c)) : page rendue en chaîne AVANT marqueur et purge ; un rendu qui échoue ne perd rien.
  it "page des codes dont le rendu échoue : 500 journalisé, ni marqueur ni purge ; le GET suivant affiche les codes" do
    fill_all!
    post_form("/install/run")
    installer.instance_variable_get(:@runner).join
    get "/install/progress"
    allow(installer).to receive(:template).and_wrap_original { |original, name| name == "done" ? raise("gabarit") : original.call(name) }
    expect { reveal! }.to output(/erreur RuntimeError/).to_stderr
    expect([ last_response.status, File.exist?(store.codes_shown_path) ]).to eq([ 500, false ])
    allow(installer).to receive(:template).and_call_original
    expect(reveal!.body).to include(secrets["password"], "aaaa-1111")
    expect(File.exist?(store.codes_shown_path)).to be(true)
  end

  # Mineur G5 revue de code 07h35 : après la page des codes, rien dans l'assistant (variables d'instance, sessions,
  # runner, en profondeur) ne garde le mot de passe, un code de secours ni le lien TOTP.
  # G5 FINAL : Permissions-Policy (tout refusé) sur CHAQUE réponse de l'assistant ; pas de HSTS.
  it "Permissions-Policy (tout refusé) sur chaque réponse : page, CSS, redirection, CSRF refusé, 404, /up ; jamais de HSTS" do
    policy = Seuil::Installer::Headers::PERMISSIONS_POLICY
    calls = [ -> { get "/install" }, -> { get "/install/installer.css" }, -> { get "/ailleurs" }, -> { get "/up" },
              -> { post "/install/token", "token" => "x", "csrf" => "y" } ]
    fill_all!
    calls += [ -> { get "/install/address" }, -> { post "/install/address", "csrf" => "faux" }, -> { delete "/install/done" } ]
    seen = calls.map do |call|
      call.call
      [ last_response.status, last_response.headers["permissions-policy"], last_response.headers.key?("strict-transport-security") ]
    end
    expect(seen.map(&:first)).to include(200, 303, 403, 404, 503)
    expect(seen.map { |_, header, hsts| [ header, hsts ] }).to all(eq([ policy, false ]))
  end

  # Double clic : la page rendue reste 30 s dans la session (:revealed), SEUL endroit ; un GET de page
  # de la session l'efface ; ensuite plus rien.
  it "après la page des codes : seule la copie de rejeu (session[:revealed]) garde un secret ; après un GET de page, plus rien" do
    fill_all!
    wait_install!
    expect(last_response.body).to include(secrets["password"], "aaaa-1111")
    sessions = installer.instance_variable_get(:@sessions).values
    expect(sessions.count { |session| session[:revealed] }).to eq(1)
    copy = sessions.filter_map { |session| session[:revealed] }.first
    expect(copy[:response][2]).to include(secrets["password"])
    get "/install/done"
    # Toutes les chaînes atteignables depuis l'assistant, en octets (certaines sont binaires : gabarits, corps lus).
    strings = []
    walk = lambda do |object, seen|
      next if seen[object.object_id]

      seen[object.object_id] = true
      case object
      when String then strings << object.b
      when Hash then object.each_pair { |pair| pair.each { |item| walk.call(item, seen) } }
      when Array then object.each { |value| walk.call(value, seen) }
      when Numeric, Symbol, NilClass, TrueClass, FalseClass, Proc, Method, Thread, Mutex, Module then nil
      else object.instance_variables.each { |name| walk.call(object.instance_variable_get(name), seen) }
      end
    end
    walk.call(installer, {})
    held = ->(text) { strings.any? { |string| string.include?(text.b) } }
    expect([ secrets["password"], "aaaa-1111", secrets["totp_uri"] ].map { |text| held.call(text) }).to eq([ false, false, false ])
  end

  # Revue de code i-m3 : page rouverte après 15 min → message clair, jamais de 500 ni de secret ; le chemin vers l'application
  # reste donné, sans case à cocher (plus rien à noter).
  it "page des codes expirée : « déjà affichées », sans secret ni erreur, l'adresse reste" do
    fill_all!
    wait_install!
    now[0] += 15 * 60 + 1
    page!("/install/done")
    body = last_response.body
    expect([ last_response.status, body.include?("ont déjà été affichées"), body.include?(secrets["password"]),
             body.include?('action="https://accueil.exemple.ch/app"'), body.include?("f-confirm") ]).to eq([ 200, true, false, true, false ])
    post "/install/done", "confirm" => "1" # envoi forgé sans CSRF : refusé, sans erreur interne
    expect(last_response.status).to eq(403)
  end

  it "une fois installé : tout est fermé (404), jeton compris, pour toute autre session" do
    fill_all!
    wait_install!
    clear_cookies
    get "/install"
    expect(last_response.status).to eq(404)
    post "/install/token", "token" => "t" * 64
    expect(last_response.status).to eq(404)
    fresh = described_class.new(store: store, token: "t" * 64, check_class: check_class)
    expect(Rack::MockRequest.new(fresh).get("/install").status).to eq(404)
  end

  # G5 FINAL L3a : le contrôle « installation interrompue » ouvre une connexion MySQL ; plus AUCUNE pour une requête sans
  # session authentifiée (écran du jeton, jeton faux, autre chemin) ; la page de reprise vient après le jeton.
  it "installation interrompue (base non vide, sans marqueur) : 0 connexion sans jeton ; page de reprise après le jeton" do
    verdicts["seuil_production"] = :not_empty
    page!("/install")
    post "/install/token", "token" => "x" * 64, "csrf" => csrf
    get "/install/database"
    get "/install/progress"
    expect([ checked.size, last_response.status ]).to eq([ 0, 303 ])
    page!("/install")
    post "/install/token", "token" => "t" * 64, "csrf" => csrf
    follow_redirect! while last_response.redirect?
    expect([ last_response.status, checked.size ]).to eq([ 409, 1 ])
    expect(last_response.body).to include("Installation interrompue", "down -v", "bin/community-restore")
    expect(last_response.body).not_to include("name=\"token\"")
    get "/install/summary"
    expect(last_response.status).to eq(409) # aucun écran d'installation ; contrôle mis en cache 10 s
  end

  it "échec d'une étape : page d'échec sans marqueur, nouvel essai possible" do
    calls = 0
    flaky = lambda do |_env, argv, io|
      calls += 1
      io&.write(JSON.generate(secrets))
      !(argv.include?("db:prepare") && calls == 1)
    end
    installer.instance_variable_set(:@runner_options, { command: flaky })
    fill_all!
    wait_install!
    expect([ last_response.status, last_response.body ]).to match([ 500, include("a échoué", "Réessayer") ])
    expect(store).not_to be_installed
    wait_install!
    expect(last_request.path).to eq("/install/done")
  end

  it "ne met jamais le jeton, un mot de passe ni un secret dans le journal" do
    secret_values = [ "t" * 64, "p" * 40, secrets["password"] ] + store.values.values_at(*Seuil::Installer::ConfigStore::GENERATED_SECRETS)
    clean_log = satisfy("ne contient aucun secret") { |text| secret_values.none? { |secret| text.include?(secret) } }
    expect do
      page!("/install")
      post "/install/token", "token" => "faux", "csrf" => csrf
      fill_all!(mail: { "host" => "smtp.exemple.ch", "port" => "587", "password" => "p" * 40, "from" => "a@exemple.ch" })
      wait_install!
    end.to output(a_string_including("jeton refusé", "jeton accepté", "installation lancée").and(clean_log)).to_stderr
  end

  it "change de langue (FR, DE, EN) et garde le choix" do
    get "/install?lang=de"
    expect(last_response.body).to include("Installationstoken", 'lang="de"')
    get "/install?lang=en"
    expect(last_response.body).to include("Installation token")
    get "/install"
    expect(last_response.body).to include("Installation token")
  end

  it "note la langue choisie dans le marqueur de fin, pour la page d'attente de la porte" do
    get "/install?lang=de"
    fill_all!
    wait_install!
    expect(File.read(store.marker_path).split[1]).to eq("de")
  end

  it "a les mêmes textes en français, allemand et anglais" do
    keys = ->(node, prefix = nil) { node.flat_map { |k, v| v.is_a?(Hash) ? keys.call(v, [ prefix, k ].compact.join(".")) : [ [ prefix, k ].compact.join(".") ] } }
    fr = keys.call(described_class::LOCALES.fetch("fr")).sort
    expect(keys.call(described_class::LOCALES.fetch("de")).sort).to eq(fr)
    expect(keys.call(described_class::LOCALES.fetch("en")).sort).to eq(fr)
  end

  it "répond 503 sur /up tant que l'installation n'est pas faite, et sert sa feuille de style" do
    get "/up"
    expect(last_response.status).to eq(503)
    get "/install/installer.css"
    expect([ last_response.status, last_response.content_type ]).to eq([ 200, "text/css" ])
  end
end
