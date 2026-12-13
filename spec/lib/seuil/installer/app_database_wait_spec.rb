# frozen_string_literal: true

require "spec_helper"
require "cgi"
require "rack/test"
require "tmpdir"
require_relative "../../../../lib/seuil/installer/app"

# Exigences couvertes : V2-21 (geste du 10/12, Axionyx 09h52-09h54) : MySQL pas encore prêt juste après « up -d ».
# Le test de connexion réessaie côté serveur par une page d'attente rechargée chaque seconde (un essai de 2 s au plus
# par seconde et par session, 30 s au plus depuis le clic, horloge du serveur) ; seules les erreurs « pas encore prêt »
# réessaient ; identifiants, hôte inconnu et tout code inconnu échouent aussitôt.
RSpec.describe Seuil::Installer::App do
  include Rack::Test::Methods

  let(:store) do
    Seuil::Installer::ConfigStore.new(File.join(Dir.mktmpdir, "config"), migration_dir: File.join(Dir.mktmpdir, "migration"))
  end
  let(:now) { [ Time.utc(2026, 12, 10, 9) ] }
  let(:script) { [] }  # résultats rendus dans l'ordre, puis :ok
  let(:calls) { [] }   # délai demandé à chaque essai
  let(:ports) { [] }   # port de chaque essai
  let(:check_class) do
    script = self.script
    calls = self.calls
    ports = self.ports
    Class.new do
      define_method(:initialize) { |settings, timeout: 5| (@timeout = timeout) && (@port = settings[:port]) }
      define_method(:call) do
        calls << @timeout
        ports << @port
        status, code, retryable = script.shift || [ :ok, nil, false ]
        Seuil::Installer::DatabaseCheck::Result.new(status: status, code: code, retryable: retryable, account: :app)
      end
    end
  end
  let(:installer) { described_class.new(store: store, token: "t" * 64, check_class: check_class, clock: -> { now.first }) }
  let(:refused) { [ :unreachable, 2003, true ] }
  let(:session_csrf) { [] }

  before do
    store.generate!
    # Contrôle « installation interrompue » (toutes les 10 s) : hors sujet ici, il ne compte pas parmi les essais.
    allow(installer).to receive(:interrupted?).and_return(false)
  end

  after { FileUtils.remove_entry(File.dirname(store.dir)) }

  def app = installer
  def csrf = last_response.body[/name="csrf" value="(\h{64})"/, 1]

  def authenticate!
    get "/install"
    post "/install/token", "token" => "t" * 64, "csrf" => csrf
    follow_redirect! while last_response.redirect?
    session_csrf.replace([ csrf ]) # jeton de la session (la page d'attente n'a pas de formulaire)
  end

  def click(action)
    post "/install/database", "mode" => "bundled", "name" => "seuil_production", "action" => action, "csrf" => session_csrf.first
  end

  def reload_after(seconds)
    now[0] += seconds
    get "/install/database/wait"
  end

  it "refus, refus, puis succès au 3e essai : « Continuer » mène à l'écran suivant sans 2e clic" do
    authenticate!
    script.push(refused, refused)
    click("next")
    expect(last_response.location).to end_with("/install/database/wait")
    follow_redirect!
    expect([ last_response.status, last_response.body ]).to match([ 200, /La base de données démarre…/ ])
    expect(last_response.body).to include('<meta http-equiv="refresh" content="1">')
    reload_after(1) # 2e essai : refus
    expect(last_response.status).to eq(200)
    reload_after(1) # 3e essai : succès
    expect(last_response.location).to end_with("/install/address")
    expect(calls).to eq([ 5, 2, 2 ]) # clic : délai normal ; attente : connexion de 2 s
  end

  it "« Tester » : succès après l'attente → verdict vert sur l'écran 2, jamais l'écran suivant" do
    authenticate!
    script.push(refused)
    click("test")
    reload_after(1)
    expect([ last_response.status, last_response.body.include?("Connexion réussie") ]).to eq([ 200, true ])
  end

  it "mauvais mot de passe : échec aussitôt, un seul essai, vrai message, base fournie COMME externe (2005 : selon le mode)" do
    authenticate!
    script.push([ :denied, 1045, false ])
    click("next")
    expect([ last_response.status, last_response.body.include?("Identifiants refusés"), calls.size ]).to eq([ 422, true, 1 ])
    script.push([ :denied, 1045, false ])
    post "/install/database", "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3306",
                              "app_user" => "app", "app_password" => "a" * 40, "admin_user" => "adm", "admin_password" => "b" * 40,
                              "action" => "next", "csrf" => session_csrf.first
    expect([ last_response.status, last_response.body.include?("Identifiants refusés"), calls.size ]).to eq([ 422, true, 2 ])
  end

  it "plafond de 30 s (horloge injectée) : écran 2 avec le message et les valeurs, attente purgée" do
    authenticate!
    script.push(*Array.new(40) { refused })
    click("next")
    29.times { reload_after(1) }
    expect(last_response.status).to eq(200) # 29 s : on attend encore
    reload_after(1)
    expect([ last_response.status, last_response.body ]).to match([ 422, /ne répond toujours pas après 30 secondes.*attendez qu&#39;il soit prêt/m ])
    expect(last_response.body).to include('value="seuil_production"')
    get "/install/database/wait" # attente purgée : retour à l'écran 2, aucun essai
    expect([ last_response.location.to_s.end_with?("/install/database"), calls.size ]).to eq([ true, 31 ])
  end

  # revue de code 09h00 : un 2e envoi aux valeurs CHANGÉES remplace l'attente (essai aussitôt, nouvelles valeurs) ; l'écran 2
  # redemandé (retour arrière) abandonne l'attente et purge les valeurs gardées.
  it "port corrigé pendant l'attente : nouvel essai aussitôt avec le NOUVEAU port ; retour à l'écran 2 : attente purgée" do
    authenticate!
    script.push(refused)
    post "/install/database", "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3307",
                              "app_user" => "app", "app_password" => "a" * 40, "admin_user" => "adm", "admin_password" => "b" * 40,
                              "action" => "next", "csrf" => session_csrf.first
    expect(last_response.location).to end_with("/install/database/wait")
    post "/install/database", "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3306",
                              "app_user" => "app", "app_password" => "a" * 40, "admin_user" => "adm", "admin_password" => "b" * 40,
                              "action" => "next", "csrf" => session_csrf.first
    expect([ last_response.location.to_s.end_with?("/install/address"), ports ]).to eq([ true, %w[3307 3306] ])
    script.push(refused)
    click("next")
    get "/install/database" # retour arrière : abandon
    expect(installer.instance_variable_get(:@sessions).values.map { |session| session.key?(:db_wait) }).to all(be(false))
    get "/install/database/wait"
    expect(last_response.location).to end_with("/install/database")
  end

  # Axionyx 10h04 : 2005 (hôte inconnu) réessayé en mode « bundled » seulement (hôte « mysql » imposé par compose, absent
  # du DNS pendant un redémarrage) ; en mode base externe, échec aussitôt (faute de frappe possible).
  it "2005 : réessayé pour la base fournie, échec aussitôt pour une base externe" do
    authenticate!
    unknown_host = [ :unreachable, 2005, false ]
    script.push(unknown_host)
    click("next")
    expect(last_response.location).to end_with("/install/database/wait")
    reload_after(1)
    expect([ last_response.location.to_s.end_with?("/install/address"), calls.size ]).to eq([ true, 2 ])
    get "/install/database"
    script.push(unknown_host)
    post "/install/database", "mode" => "external", "name" => "seuil_ext", "host" => "db.exempel.ch", "port" => "3306",
                              "app_user" => "app", "app_password" => "a" * 40, "admin_user" => "adm", "admin_password" => "b" * 40,
                              "action" => "next", "csrf" => session_csrf.first
    expect([ last_response.status, last_response.body.include?("Serveur injoignable"), calls.size ]).to eq([ 422, true, 3 ])
  end

  # G5 FINAL M2 : écran 2, base externe : chiffrement choisi (3 choix, « exiger » coché par défaut) ; « vérifier » sans CA
  # le dit au résultat ; 2026 → message TLS, jamais « injoignable ».
  it "base externe : choix du chiffrement à l'écran ; vérifier sans CA = « certificats du système » ; 2026 = message TLS" do
    authenticate!
    get "/install/database"
    form = last_response.body
    expect(%w[required verify disabled].map { |mode| form.include?(%(name="tls" value="#{mode}")) } + [ form.include?('value="required" checked') ])
      .to all(be(true))
    external = { "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3306", "app_user" => "app",
                 "app_password" => "a" * 40, "admin_user" => "adm", "admin_password" => "b" * 40, "action" => "test",
                 "tls" => "verify", "csrf" => session_csrf.first }
    post "/install/database", external
    expect(last_response.body).to include("Connexion réussie", "Autorité : certificats du système.")
    expect(form.include?('name="ssl_ca"')).to be(false) # plus aucun chemin saisi
    allow(Seuil::Installer::Forms).to receive(:provided_ca).and_return(:file)
    post "/install/database", external
    expect(last_response.body).to include("Autorité : fichier fourni (SEUIL_DB_CA_FILE).")
    allow(Seuil::Installer::Forms).to receive(:provided_ca).and_return(:unreadable)
    post "/install/database", external
    expect([ last_response.status, last_response.body.include?("SEUIL_DB_CA_FILE n&#39;est pas lisible") ||
             last_response.body.include?("SEUIL_DB_CA_FILE n'est pas lisible"), last_response.body.include?('id="tls-err"') ])
      .to eq([ 422, true, true ])
    allow(Seuil::Installer::Forms).to receive(:provided_ca).and_call_original
    script.push([ :tls, 2026, false ])
    post "/install/database", external
    expect([ last_response.status, last_response.body.include?("Connexion chiffrée impossible"),
             last_response.body.include?("Serveur injoignable"), calls.size ]).to eq([ 422, true, false, 3 ])
  end

  # 3159 : « Désactivé » contre un serveur qui exige TLS. Le message cite les choix par leurs LIBELLÉS de
  # l'écran, dans chaque langue (interpolés, jamais copiés) : un libellé changé changerait le message avec lui.
  it "3159 : « le serveur exige une connexion chiffrée », choix cités par leurs libellés exacts (FR, DE, EN), non réessayé" do
    locales = YAML.load_file(File.expand_path("../../../../lib/seuil/installer/locales.yml", __dir__))
    authenticate!
    external = { "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3306", "app_user" => "app",
                 "app_password" => "a" * 40, "admin_user" => "adm", "admin_password" => "b" * 40, "action" => "test",
                 "tls" => "disabled", "csrf" => session_csrf.first }
    seen = %w[fr de en].map do |lang|
      script.push([ :insecure, 3159, false ])
      post "/install/database?lang=#{lang}", external
      choices = locales.fetch(lang).fetch("database").values_at("tls_required", "tls_verify").map { |label| label.sub(/\s*\([^)]*\)\z/, "") }
      body = CGI.unescapeHTML(last_response.body)
      [ last_response.status, choices.all? { |label| body.include?(label) }, body.include?("%{"), body.include?(locales.dig(lang, "database", "tls_required")) ]
    end
    expect(seen).to eq([ [ 422, true, false, true ] ] * 3) # libellé complet présent : le bouton radio ; le message cite sans « (par défaut) »
    expect(calls.size).to eq(3) # un essai par clic, aucun réessai
    expect(CGI.unescapeHTML(last_response.body)).to include("The server requires an encrypted connection: choose “Require” or “Verify the certificate”.")
  end

  it "aucun message d'état ne garde un %{…} non rempli, dans aucune langue" do
    locales = YAML.load_file(File.expand_path("../../../../lib/seuil/installer/locales.yml", __dir__))
    placeholders = locales.values.flat_map { |lang| lang.dig("database", "status").values.join.scan(/%\{(\w+)\}/).flatten }.uniq
    expect(placeholders).to eq(%w[required verify])
  end

  # Essai d'installation en conteneurs du 10/12 : un mot de passe trop court est refusé à l'écran AVANT tout test (aucune connexion tentée avec
  # lui), sous le champ fautif, sans la valeur.
  it "mot de passe de base trop court : refus sous le champ, sans la valeur, AUCUN test de connexion" do
    authenticate!
    short = "court-#{'z' * 21}"
    post "/install/database", "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3306",
                              "app_user" => "app", "app_password" => short, "admin_user" => "adm", "admin_password" => "b" * 40,
                              "tls" => "required", "action" => "test", "csrf" => session_csrf.first
    body = last_response.body
    expect([ last_response.status, calls.size, body.include?(short), body.include?("Connexion réussie") ]).to eq([ 422, 0, false, false ])
    expect(body).to match(%r{id="f-app_password-err">32 caractères au moins \(exigé par Arc Seuil\)})
    expect(body).not_to include('id="f-admin_password-err"')
  end

  it "un essai au plus par seconde (deux onglets) ; 2e clic pendant l'attente : ni essai ni minuterie remise à zéro" do
    authenticate!
    script.push(*Array.new(40) { refused })
    click("next")
    3.times { get "/install/database/wait" } # même seconde : aucun essai de plus
    expect(calls.size).to eq(1)
    now[0] += 20
    click("next")
    expect([ last_response.location.to_s.end_with?("/install/database/wait"), calls.size ]).to eq([ true, 1 ])
    reload_after(10) # 30 s depuis le 1er clic : plafond atteint, minuterie d'origine
    expect(last_response.status).to eq(422)
  end

  it "sans session de l'assistant : aucune connexion sortante ; sans attente en cours : retour à l'écran 2" do
    get "/install/database/wait"
    expect([ last_response.location.to_s.end_with?("/install"), calls.size ]).to eq([ true, 0 ])
    authenticate!
    get "/install/database/wait"
    expect([ last_response.location.to_s.end_with?("/install/database"), calls.size ]).to eq([ true, 0 ])
  end

  it "les valeurs (mots de passe compris) ne vont jamais dans la page d'attente ni dans l'URL" do
    authenticate!
    script.push(refused)
    click("next")
    follow_redirect!
    secrets = store.values.values_at("SEUIL_DATABASE_PASSWORD", "SEUIL_DATABASE_ADMIN_PASSWORD")
    expect([ last_request.url, last_response.body ]).to all(satisfy { |text| secrets.none? { |secret| text.include?(secret) } })
  end
end
