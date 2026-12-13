# frozen_string_literal: true

require "spec_helper"
require "yaml"
require "tmpdir"
require "fileutils"
require "rack/test"
require_relative "../../../../lib/seuil/installer/app"

# Exigences couvertes : V2-21, V2-22. Geste du 10/12 (ROUGE, codes perdus) : la porte envoie « pas encore
# affichées : ouvrez /install/done » ; ce GET direct, sans passer par la page de suivi, doit montrer les codes une fois
# et poser codes-shown (Axionyx 10h27-10h28, grille revue de code 09h28).
RSpec.describe Seuil::Installer::App do
  include Rack::Test::Methods

  let(:store) { Seuil::Installer::ConfigStore.new(Dir.mktmpdir).tap(&:generate!) }
  let(:now) { [ Time.utc(2026, 12, 9, 20) ] }
  let(:secrets) { { "login" => "admin.local", "password" => "Mot2PasseGénéré123456", "totp_uri" => "otpauth://totp/Arc%20Seuil:admin.local?secret=JBSWY3DPEHPK3PXP",
                    "recovery_codes" => %w[aaaa-1111 bbbb-2222] } }
  let(:check_class) do
    Class.new do
      define_method(:initialize) { |*, **| nil }
      define_method(:call) { Seuil::Installer::DatabaseCheck::Result.new(status: :ok, account: :app) }
    end
  end
  let(:gate) { Queue.new } # la commande Rails simulée attend ce signal : installation tenue « en cours »
  let(:command) do
    secrets = self.secrets
    gate = self.gate
    lambda do |_env, argv, io|
      gate.pop if argv.include?("seuil:install")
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

  def launch!
    page!("/install")
    post_form("/install/token", "token" => "t" * 64)
    post_form("/install/database", "mode" => "bundled", "name" => "seuil_production", "action" => "next")
    post_form("/install/address", "url" => "https://accueil.exemple.ch/")
    post_form("/install/tenant", "tenant_name" => "Acme SA", "slug" => "acme", "login" => "admin.local", "admin_name" => "Nom")
    post_form("/install/mail", "skip" => "1")
    post "/install/run", "csrf" => csrf
  end

  def finish!
    gate << true
    installer.instance_variable_get(:@runner).join
  end

  # Bouton « Afficher » (G5 FINAL L4) : POST + CSRF du propriétaire ; le GET n'a aucun effet.
  def reveal!
    post "/install/done", "csrf" => session[:csrf]
    follow_redirect! while last_response.redirect?
    last_response
  end

  def session = installer.instance_variable_get(:@sessions).values.find { |s| s[:sid] == installer.instance_variable_get(:@owner) }

  # G5 FINAL M1 : un tiers qui joint le port verrouille l'assistant par 10 jetons faux ; il n'efface plus aucune session.
  it "10 jetons faux d'un tiers pendant l'installation : verrou, mais la session du propriétaire mène toujours aux codes" do
    launch!
    intruder = Rack::Test::Session.new(app)
    intruder.get "/install"
    forged = intruder.last_response.body[/name="csrf" value="(\h{64})"/, 1]
    10.times { intruder.post "/install/token", "token" => "x" * 64, "csrf" => forged }
    expect(intruder.last_response.status).to eq(429)
    finish!
    page!("/install/done")
    body = reveal!.body
    expect([ last_response.status, body.include?(secrets["password"]) ]).to eq([ 200, true ])
  end

  # G5 FINAL L4 : le GET (préchargement, aperçu de lien) n'a AUCUN effet : bouton seulement ; le POST montre les codes une
  # fois ; rejoué (rechargement), il dit « déjà affichées ».
  it "/install/done en direct après la fin : GET = bouton sans effet ; POST = codes une fois, codes-shown ; POST rejoué = « déjà affichées »" do
    launch!
    finish!
    button = 2.times.map { page!("/install/done").body }.last
    expect([ button.include?(secrets["password"]), button.include?('<form method="post" action="/install/done">'),
             session[:secrets], session[:done_at], File.exist?(store.codes_shown_path) ]).to eq([ false, true, nil, nil, false ])
    first = reveal!.body
    expect([ first.include?(secrets["password"]), first.include?("aaaa-1111"), File.exist?(store.codes_shown_path),
             session[:done_at] ]).to eq([ true, true, true, now.first ])
    second = reveal!.body
    expect([ second.include?(secrets["password"]), second.include?("ont déjà été affichées") ]).to eq([ false, true ])
  end

  # Double clic sur « Afficher » (revue de code 10h36, Axionyx 11h36) : le navigateur garde la DERNIÈRE réponse ; le POST rejoué
  # par la même session, avec le même CSRF et le même formulaire, dans les 30 s, reçoit donc la MÊME page des codes.
  def button_form
    body = page!("/install/done").body
    { "csrf" => body[/name="csrf" value="(\h{64})"/, 1], "reveal" => body[/name="reveal" value="(\h{32})"/, 1] }
  end

  def click(form)
    post "/install/done", form
    last_response
  end

  it "double clic : même session, même CSRF, même formulaire, < 30 s → la MÊME page, mot de passe dans les deux réponses" do
    launch!
    finish!
    form = button_form
    first, second = 2.times.map { click(form) }
    expect([ first.body.include?(secrets["password"]), second.body, second.status, second.headers["cache-control"] ])
      .to eq([ true, first.body, 200, "no-store" ])
    get "/install/installer.css" # la feuille de style de la page des codes ne compte pas comme un GET de page
    now[0] += 30
    expect(click(form).body).to include(secrets["password"])
    now[0] += 1 # 31 s après l'affichage : mémoire purgée
    expect([ click(form).body.include?(secrets["password"]), last_response.body.include?("ont déjà été affichées"),
             session.key?(:revealed) ]).to eq([ false, true, false ])
  end

  # Depuis le rejeu de 30 s (f8683abf), « un rechargement ne les montrerait plus » était faux ; « passé 30 s » le serait
  # dans l'autre sens (l'assistant sort dès codes-shown et migrate finis) : conditionnel de prudence.
  it "avertissement de la page des codes : au conditionnel, jamais « ne les montrerait plus » (FR, DE, EN)" do
    warnings = YAML.load_file(File.expand_path("../../../../lib/seuil/installer/locales.yml", __dir__)).transform_values { |lang| lang.dig("done", "warning") }
    expect(warnings).to eq(
      "fr" => "Notez ces informations maintenant : elles ne sont affichées qu'une seule fois. Ne rechargez pas cette page : Arc Seuil prend le relais en quelques secondes, et un rechargement pourrait ne plus les montrer.",
      "de" => "Notieren Sie diese Angaben jetzt: Sie werden nur ein einziges Mal angezeigt. Laden Sie diese Seite nicht neu: Arc Seuil übernimmt in wenigen Sekunden, und nach einem Neuladen wären sie möglicherweise nicht mehr zu sehen.",
      "en" => "Write these down now: they are shown only once. Do not reload this page: Arc Seuil takes over within seconds, and a reload might no longer show them."
    )
  end

  it "rejeu refusé : autre formulaire (2e onglet), autre jeton, identifiant absent ou forgé, autre session, après un GET → « déjà affichées »" do
    launch!
    finish!
    form = button_form
    other_tab = button_form
    expect(click(form).body).to include(secrets["password"])
    variants = [ other_tab, form.merge("reveal" => nil), form.merge("reveal" => "0" * 32), form.merge("reveal" => form["reveal"].upcase) ]
    replies = variants.map { |variant| click(variant).body }
    expect(replies.map { |body| [ body.include?(secrets["password"]), body.include?("ont déjà été affichées") ] }).to all(eq([ false, true ]))
    intruder = Rack::Test::Session.new(app)
    intruder.post "/install/done", form
    expect([ intruder.last_response.status, intruder.last_response.body.include?(secrets["password"]) ]).to eq([ 404, false ])
    expect(click(form).body).to include(secrets["password"]) # le bon formulaire rejoue toujours
    page!("/install/done") # GET de page de la session : mémoire effacée
    expect([ session.key?(:revealed), click(form).body.include?(secrets["password"]) ]).to eq([ false, false ])
  end

  it "GET de /install/done avant la fin : page de suivi « en cours » qui se recharge, jamais « déjà affichées »" do
    launch!
    get "/install/done"
    expect(last_response.location).to end_with("/install/progress")
    follow_redirect!
    expect([ last_response.status, last_response.body.include?('http-equiv="refresh"'),
             last_response.body.include?("déjà affichées"), File.exist?(store.codes_shown_path) ]).to eq([ 200, true, false, false ])
    finish!
  end

  it "deux onglets (suivi et /install/done) : le mot de passe dans EXACTEMENT une réponse, l'autre « déjà affichées »" do
    launch!
    finish!
    page!("/install/progress") # onglet de suivi : bouton
    page!("/install/done") # 2e onglet ouvert par le lien de la porte : bouton
    tab_done = reveal!.body # bouton du 2e onglet
    tab_progress = reveal!.body # bouton de l'onglet de suivi, cliqué ensuite
    expect([ tab_done, tab_progress ].count { |body| body.include?(secrets["password"]) }).to eq(1)
    expect(tab_progress).to include("ont déjà été affichées, dans un autre onglet")
  end

  it "GET direct, marqueur impossible à écrire (EROFS) : secrets gardés ; HEAD direct : rien pris, rien posé" do
    launch!
    finish!
    head "/install/done"
    expect([ last_response.status, session[:secrets], session[:done_at], File.exist?(store.codes_shown_path) ]).to eq([ 200, nil, nil, false ])
    allow(store).to receive(:mark_codes_shown!).and_raise(Errno::EROFS)
    expect { reveal! }.to output(/marqueur codes-shown non écrit : Errno::EROFS/).to_stderr
    allow(store).to receive(:mark_codes_shown!).and_call_original
    expect([ reveal!.body.include?(secrets["password"]), File.exist?(store.codes_shown_path) ]).to eq([ true, true ])
  end

  it "secrets perdus SANS avoir été montrés (plafond de 15 min) : « plus disponibles », seuil:rescue_account, jamais « déjà affichées »" do
    launch!
    finish!
    get "/install/progress" # fin vue (heure de fin notée), page des codes jamais rendue
    now[0] += Seuil::Installer::App::DONE_TTL + 1
    page!("/install/done")
    expect(last_response.body).not_to include("Afficher les informations") # plus rien à afficher : pas de bouton
    body = reveal!.body
    expect([ body.include?(secrets["password"]), body.include?("ne sont plus disponibles"), body.include?("déjà affichées"),
             File.exist?(store.codes_shown_path) ]).to eq([ false, true, false, false ])
  end
end
