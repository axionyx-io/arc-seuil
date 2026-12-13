# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require_relative "../../../../lib/seuil/installer/forms"

# Exigences couvertes : V2-21, SECU-05. Essai d'installation en conteneurs du 10/12 (Axionyx 12h31-12h32, revue de code 11h31-11h32) : l'écran 2 acceptait
# un mot de passe de base externe que la production refuse au démarrage (ProductionSecrets) ; l'installation échouait
# alors à l'étape « database ». Même règle à l'écran, par APPEL de ProductionSecrets.issues (verdicts structurés, jamais une copie ni un texte analysé) ;
# forms.rb chargé SEUL ici (sans Rails ni ActiveSupport).
RSpec.describe Seuil::Installer::Forms do
  let(:params) do
    { "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3306", "app_user" => "app",
      "app_password" => "a" * 40, "admin_user" => "adm", "admin_password" => "b" * 40 }
  end
  let(:example) do
    File.readlines(File.expand_path("../../../../.env.example", __dir__)).grep(/\A[A-Z_]+=/).to_h { |line| line.chomp.split("=", 2) }
  end

  it "par champ : 27 et 31 car. → db_password_short ; valeur de .env.example ou gabarit → db_password_example ; 32 et 40 acceptés" do
    cases = { "a" * 27 => "db_password_short", "a" * 31 => "db_password_short", example.fetch("SEUIL_DATABASE_PASSWORD") => "db_password_example",
              example.fetch("SEUIL_DATABASE_ADMIN_PASSWORD") => "db_password_example", "<A_REMPLIR>" => "db_password_example",
              "generate-me" => "db_password_example", "a" * 32 => nil, "z" * 40 => nil }
    seen = %w[app_password admin_password].flat_map do |field|
      cases.map { |value, _| described_class.database(params.merge(field => value), {}).last.slice("app_password", "admin_password") }
    end
    expected = %w[app_password admin_password].flat_map { |field| cases.values.map { |error| error ? { field => error } : {} } }
    expect(seen).to eq(expected)
  end

  # problems nomme aussi les AUTRES secrets obligatoires absents de cet environnement réduit (SECRET_KEY_BASE vide…) :
  # seuls les problèmes des deux mots de passe comptent, comme à l'écran.
  def db_problems(env) = Seuil::ProductionSecrets.problems(env, db_task: true).grep(/\ASEUIL_DATABASE_(ADMIN_)?PASSWORD /)

  it "règle de l'écran = règle du démarrage : chaque mot de passe accepté passe ProductionSecrets, chaque refusé y échoue" do
    samples = [ "a" * 27, "a" * 31, "a" * 32, "x" * 200, "<A_REMPLIR>", "generate-me", example.fetch("SEUIL_DATABASE_PASSWORD") ]
    verdicts = samples.map do |value|
      screen = described_class.database(params.merge("app_password" => value, "admin_password" => value), {}).last
      boot = db_problems("SEUIL_DATABASE_PASSWORD" => value, "SEUIL_DATABASE_ADMIN_PASSWORD" => value)
      [ screen.key?("app_password") && screen.key?("admin_password"), !boot.empty? ]
    end
    expect(verdicts).to all(satisfy { |screen, boot| screen == boot })
    coherent = samples.map do |value|
      env = { "SEUIL_DATABASE_PASSWORD" => value, "SEUIL_DATABASE_ADMIN_PASSWORD" => value }
      Seuil::ProductionSecrets.problems(env, db_task: true) ==
        Seuil::ProductionSecrets.issues(env, db_task: true).map { |name, kind| "#{name} #{Seuil::ProductionSecrets::MESSAGES.fetch(kind)}" }
    end
    expect(coherent).to all(be(true))
    expect(verdicts.map(&:first)).to eq([ true, true, false, false, true, true, true ])
  end

  # Axionyx 14h18 : l'écran refuse ce que MySQL 8.4.11 refuse (plus de 256 octets, mesuré : ERROR 1396 à 257).
  it "256 octets acceptés, 257 refusés (invalid_db_password), 200 caractères au plus ; par champ" do
    ok256 = "é" * 56 + "a" * 144     # 200 caractères, 256 octets
    over = "é😀" * 43                 # 86 caractères, 258 octets
    cases = { ok256 => nil, "#{'é' * 56}#{'a' * 145}" => "invalid_db_password", "é" * 128 => nil, "#{'é' * 128}a" => "invalid_db_password",
              over => "invalid_db_password", "a" * 201 => "invalid_db_password", "a\tb#{'c' * 40}" => "invalid_db_password" }
    expect([ ok256.length, ok256.bytesize, over.bytesize ]).to eq([ 200, 256, 258 ])
    seen = %w[app_password admin_password].flat_map do |field|
      cases.map { |value, _| described_class.database(params.merge(field => value), {}).last.slice("app_password", "admin_password") }
    end
    expect(seen).to eq(%w[app_password admin_password].flat_map { |field| cases.values.map { |error| error ? { field => error } : {} } })
  end

  it "relais SMTP : règle inchangée (200 caractères), jamais invalid_db_password : 150 « é » (300 octets) acceptés" do
    mail = { "host" => "smtp.exemple.ch", "port" => "587", "from" => "accueil@exemple.ch" }
    expect(described_class.mail(mail.merge("password" => "é" * 150)).last).to eq({})
    expect(described_class.mail(mail.merge("password" => "é" * 201)).last).to eq("password" => "invalid_password")
  end

  it "issues ne reçoit que les deux mots de passe de la base (un gabarit ailleurs dans l'environnement n'y entre pas)" do
    allow(Seuil::ProductionSecrets).to receive(:issues).and_call_original
    described_class.database(params, {})
    expect(Seuil::ProductionSecrets).to have_received(:issues)
      .with({ "SEUIL_DATABASE_PASSWORD" => "a" * 40, "SEUIL_DATABASE_ADMIN_PASSWORD" => "b" * 40 }, db_task: true)
  end

  # Axionyx 12h36 : l'écran lit les verdicts structurés, jamais le texte de problems (qui peut être reformulé).
  it "l'écran lit issues seulement : problems indisponible, verdicts gardés ; la sorte décide du message, pas un texte" do
    allow(Seuil::ProductionSecrets).to receive(:problems).and_raise("texte analysé")
    allow(Seuil::ProductionSecrets).to receive(:issues).and_return([ [ "SEUIL_DATABASE_ADMIN_PASSWORD", :too_short ],
                                                                      [ "SEUIL_DATABASE_PASSWORD", :example ], [ "SECRET_KEY_BASE", :empty ] ])
    errors = described_class.database(params, {}).last
    expect(errors.slice("app_password", "admin_password")).to eq("app_password" => "db_password_example", "admin_password" => "db_password_short")
    expect(errors.keys).to contain_exactly("app_password", "admin_password")
  end

  it "mode FOURNI : les mots de passe GÉNÉRÉS par l'installation passent ProductionSecrets" do
    Dir.mktmpdir do |dir|
      store = Seuil::Installer::ConfigStore.new(File.join(dir, "config"), migration_dir: File.join(dir, "migration"))
      store.generate!
      env = Seuil::EnvFile.read(store.env_path).merge(Seuil::EnvFile.read(store.migration_path))
      expect([ db_problems(env), env["SEUIL_DATABASE_PASSWORD"].to_s.length >= 32, env["SEUIL_DATABASE_ADMIN_PASSWORD"].to_s.length >= 32 ])
        .to eq([ [], true, true ])
    end
  end
end
