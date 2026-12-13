# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"
require_relative "../../../../lib/seuil/installer/config_store"

# Exigences couvertes : V2-21, V2-22 (secrets générés, jamais demandés ; verrouillage), SECU-05, ADR-0006 (le mot de
# passe du compte de migration et celui de root MySQL vivent dans un volume que web et jobs ne montent jamais).
RSpec.describe Seuil::Installer::ConfigStore do
  let(:root) { Dir.mktmpdir }
  let(:store) { described_class.new(File.join(root, "config"), migration_dir: File.join(root, "migration")) }

  after { FileUtils.remove_entry(root) }

  it "génère les deux fichiers une fois (0600), secrets aléatoires, distincts et longs ; jamais réécrits ensuite" do
    expect(store.generate!).to eq(:created)
    values = store.values
    secrets = values.values_at(*described_class::GENERATED_SECRETS)
    expect(secrets).to all(match(/\A[A-Za-z0-9]{48}\z/))
    expect(secrets.uniq.size).to eq(secrets.size)
    expect(values).to include("DB_HOST" => "mysql", "SEUIL_DATABASE_USER" => "seuil", "SEUIL_DATABASE_ADMIN_USER" => "seuil_admin",
                              "SEUIL_DATABASE_NAME" => "seuil_production", "RAILS_ENV" => "production")
    expect([ store.env_path, store.migration_path ].map { |path| File.stat(path).mode & 0o777 }).to eq([ 0o600, 0o600 ])
    expect(store.generate!).to eq(:kept)
    expect(store.values).to eq(values)
  end

  it "sépare le compte de migration et root MySQL (migration.env) de l'application (seuil.env)" do
    store.generate!
    expect(store.migration_values.keys).to match_array(described_class::MIGRATION_KEYS)
    expect(store.app_values.keys & described_class::MIGRATION_KEYS).to eq([])
    app_text = File.read(store.env_path)
    expect(store.migration_values.values.none? { |secret| app_text.include?(secret) }).to be(true)
  end

  it "range les réglages de l'assistant sans perdre les secrets, le mot de passe de migration à part" do
    store.generate!
    key = store.values["SECRET_KEY_BASE"]
    store.merge!("SEUIL_HOST" => "accueil.exemple.ch", "SEUIL_DATABASE_ADMIN_PASSWORD" => "m" * 40)
    expect(store.app_values).to include("SECRET_KEY_BASE" => key, "SEUIL_HOST" => "accueil.exemple.ch")
    expect([ store.app_values.key?("SEUIL_DATABASE_ADMIN_PASSWORD"), store.migration_values["SEUIL_DATABASE_ADMIN_PASSWORD"] ]).to eq([ false, "m" * 40 ])
  end

  it "refuse les réglages sans configuration (service config pas lancé)" do
    expect { store.merge!("A" => "1") }.to raise_error(Seuil::EnvFile::Invalid)
  end

  it "pose le marqueur atomiquement" do
    store.generate!
    expect(store.installed?).to be(false)
    store.mark_installed!
    expect(store.installed?).to be(true)
    expect(Dir.children(store.dir).sort).to eq(%w[installed seuil.env])
  end

  it "note la langue de l'assistant dans le marqueur, et seulement FR, DE ou EN" do
    store.generate!
    store.mark_installed!(at: Time.utc(2026, 12, 10, 6, 30), lang: "de")
    expect(File.read(store.marker_path)).to eq("2026-12-10T06:30:00Z de\n")
    store.mark_installed!(at: Time.utc(2026, 12, 10, 6, 31), lang: "xx\nSECRET=1")
    expect(File.read(store.marker_path)).to eq("2026-12-10T06:31:00Z\n")
    expect(File.stat(store.marker_path).mode & 0o777).to eq(0o600)
  end

  # Axionyx 10/12 08h28 : Rails ne prend le port qu'une fois le schéma appliqué ET la page des codes rendue (ou DONE_TTL).
  # Un seul prédicat pour la porte (gate.rb) et la sortie de l'assistant (server.rb).
  it "ready_for_app? : schéma à jour ET (codes affichés OU installation plus vieille que DONE_TTL)" do
    store.generate!
    now = Time.utc(2026, 12, 10, 8, 0)
    store.mark_installed!
    File.utime(now - 60, now - 60, store.marker_path)
    File.write(store.migrated_path, "abc123 2026-12-10T07:59:30Z\n")
    cases = [ store.ready_for_app?("abc123", now: now) ] # migrated, codes pas affichés, 1 min : non
    store.mark_codes_shown!(at: now)
    cases << store.ready_for_app?("abc123", now: now)        # codes affichés : oui
    cases << store.ready_for_app?("autre", now: now)         # schéma périmé : non
    FileUtils.rm_f(store.codes_shown_path)
    cases << store.ready_for_app?("abc123", now: now + described_class::DONE_TTL) # 15 min passées sans codes : oui
    FileUtils.rm_f(store.migrated_path)
    cases << store.ready_for_app?("abc123", now: now + described_class::DONE_TTL) # migrate pas fini : non
    expect(cases).to eq([ false, true, false, true, false ])
  end

  it "handed_over? ne lit que le dossier de configuration (web ne monte pas /migration) ; marqueur codes-shown 0600" do
    store.generate!
    reader = described_class.new(store.dir, migration_dir: File.join(root, "absent"))
    expect(reader.handed_over?).to be(false) # pas encore installé
    store.mark_installed!
    store.mark_codes_shown!(at: Time.utc(2026, 12, 10, 8, 0))
    expect([ reader.handed_over?, File.read(store.codes_shown_path), File.stat(store.codes_shown_path).mode & 0o777 ])
      .to eq([ true, "2026-12-10T08:00:00Z\n", 0o600 ])
    expect(Seuil::Installer::ConfigStore::DONE_TTL).to eq(15 * 60)
  end

  # Axionyx 08h29 (a) : la chaîne de gate.rb (porte de web, avant Rails) reste du Ruby pur, prouvé dans un processus neuf.
  it "gate.rb et config_store.rb se chargent sans Rails ni ActiveSupport" do
    lib = File.expand_path("../../../../lib/seuil/installer", __dir__)
    script = "require #{File.join(lib, 'gate.rb').dump}; require #{File.join(lib, 'config_store.rb').dump}; " \
             "abort('Rails chargé') if defined?(Rails) || defined?(ActiveSupport); puts 'pur'"
    expect(IO.popen([ RbConfig.ruby, "-e", script ], err: %i[child out], &:read)).to eq("pur\n")
  end

  # Axionyx 10/12 10h31-10h32, revue de code 09h32 : assistant redémarré pendant que les codes attendaient (secrets en mémoire,
  # perdus) : server.rb écrit codes-lost et le dit, la porte cède aussitôt ; installation ancienne, restaurée ou déjà
  # servie : rien d'écrit ni de dit. Prouvé dans un processus neuf (server.rb sort avant Puma quand installed existe).
  # Par la commande du service (bin/seuil-boot installer), jamais server.rb seul : essai d'installation en conteneurs du 10/12, un court-circuit
  # de seuil-boot sur installed empêchait server.rb de tourner.
  def restart_installer(store)
    root = File.expand_path("../../../..", __dir__)
    env = { "SEUIL_CONFIG_DIR" => store.dir, "SEUIL_MIGRATION_DIR" => store.migration_dir }
    out = IO.popen(env, [ File.join(root, "bin/seuil-boot"), "installer" ], chdir: root, err: %i[child out], &:read)
    [ $?.exitstatus, out ]
  end

  it "assistant redémarré, installation récente sans codes-shown : codes-lost 0600 écrit, ligne au journal, porte cédée" do
    store.generate!
    store.mark_installed!
    File.write(store.migrated_path, "abc123 2026-12-10T08:00:00Z\n")
    expect(store.ready_for_app?("abc123")).to be(false) # codes en attente : la porte garde la main
    status, out = restart_installer(store)
    expect([ status, out.include?("codes de l'administrateur non affichés, perdus") && out.include?("seuil:rescue_account"),
             File.read(store.codes_lost_path).match?(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\n\z/),
             File.stat(store.codes_lost_path).mode & 0o777, store.handed_over?, store.ready_for_app?("abc123") ])
      .to eq([ 0, true, true, 0o600, true, true ])
    expect(Dir.children(store.dir).grep(/\.tmp-/)).to be_empty
  end

  it "assistant redémarré après codes affichés, ou installation de plus de 15 min (restaurée, N+1) : rien d'écrit, rien de dit" do
    store.generate!
    store.mark_installed!
    store.mark_codes_shown!
    shown = restart_installer(store)
    FileUtils.rm_f(store.codes_shown_path)
    old = Time.now - described_class::DONE_TTL - 60
    File.utime(old, old, store.marker_path)
    aged = restart_installer(store)
    done = "[installer] installation déjà faite : rien à faire\n"
    expect([ shown, aged, File.exist?(store.codes_lost_path) ]).to eq([ [ 0, done ], [ 0, done ], false ])
  end

  it "n'autorise qu'une installation à la fois" do
    store.generate!
    inner = nil
    outer = store.with_lock { inner = described_class.new(store.dir, migration_dir: store.migration_dir).with_lock { :second } ; :first }
    expect([ outer, inner ]).to eq(%i[first busy])
  end
end
