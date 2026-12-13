# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"
require_relative "../../../../lib/seuil/installer/runner"
require_relative "../../../../lib/seuil/installer/config_store"
require_relative "../../../../lib/seuil/installer/database_check"

# Exigences couvertes : V2-21, V2-22 (base créée et initialisée sans commande : db:prepare par le compte de
# migration, puis seuil:install ; marqueur posé seulement à la fin réussie ; jamais par-dessus une base non vide).
RSpec.describe Seuil::Installer::Runner do
  let(:store) { Seuil::Installer::ConfigStore.new(Dir.mktmpdir).tap(&:generate!) }
  let(:secrets) { { "login" => "admin.local", "password" => "p" * 20, "totp_uri" => "otpauth://totp/x", "recovery_codes" => %w[a b] } }
  let(:calls) { [] }
  let(:ok_check) { -> { Seuil::Installer::DatabaseCheck::Result.new(status: :ok) } }
  let(:install) { { slug: "acme", tenant_name: "Acme SA", login: "admin.local", admin_name: "Dupont, Claire" } }

  after { FileUtils.remove_entry(store.dir) }


  def command(fail_on: nil)
    lambda do |env, argv, io|
      calls << [ argv.join(" "), env ]
      io&.write(JSON.generate(secrets))
      argv.join(" ") != fail_on
    end
  end

  def runner(command: self.command, check: ok_check, lang: nil)
    described_class.new(store: store, settings: { "SEUIL_HOST" => "accueil.exemple.ch" }, install: install,
                        command: command, check: check, lang: lang)
  end

  it "note la langue de l'assistant dans le marqueur (page d'attente de la porte)" do
    run = runner(lang: "en")
    run.start
    run.join
    expect([ run.status, File.read(store.marker_path).split[1] ]).to eq([ :done, "en" ])
  end

  it "écrit la configuration, prépare la base par le compte de migration, installe, puis pose le marqueur" do
    run = runner
    expect(run.start).to be(true)
    run.join
    expect(run).to be_done
    expect(calls.map(&:first)).to eq([ "bin/rails db:prepare", "bin/rails seuil:install" ])
    expect(calls[0][1]).to include("SEUIL_DATABASE_ROLE" => "admin", "RAILS_ENV" => "production", "SEUIL_CONFIG_FILE" => store.env_path,
                                   "SEUIL_MIGRATION_FILE" => store.migration_path)
    expect(calls[1][1]).to include("SEUIL_MIGRATION_FILE" => nil) # seuil:install : compte applicatif seulement (ADR-0006)
    expect(calls[1][1]).to include("SEUIL_INSTALL_SLUG" => "acme", "SEUIL_INSTALL_ADMIN_NAME" => "Dupont, Claire", "SEUIL_INSTALL_SECRETS_FD" => "3")
    expect([ calls[1][1].key?("SEUIL_DATABASE_ROLE"), store.values["SEUIL_HOST"], store.installed? ]).to eq([ false, "accueil.exemple.ch", true ])
    expect([ run.take_secrets!, run.take_secrets!, run.start ]).to eq([ secrets, nil, false ]) # secrets rendus une seule fois
  end

  it "ne touche jamais une base non vide : échec à l'étape base, ni db:prepare ni marqueur" do
    run = runner(check: -> { Seuil::Installer::DatabaseCheck::Result.new(status: :not_empty) })
    run.start
    run.join
    expect([ run.status, run.failed_step, calls, store.installed? ]).to eq([ :failed, :database, [], false ])
  end

  # Cause montrée à l'écran (Axionyx 12h32, (i) seule) : le statut CONNU du contrôle repris, clé fermée ; aucune
  # cause pour une commande en échec (stderr au journal seulement) ni pour un statut hors liste.
  it "cause d'échec : clé du contrôle repris (fermée), aucune pour une commande en échec ou un statut inconnu" do
    result = Seuil::Installer::DatabaseCheck::Result
    causes = [ result.new(status: :not_empty), result.new(status: :denied, account: :admin), result.new(status: :tls),
               result.new(status: :insecure), result.new(status: :autre) ].map do |verdict|
      runner(check: -> { verdict }).tap { |run| run.start && run.join }.then { |run| [ run.failed_step, run.failure_cause ] }
    end
    failed = runner(command: command(fail_on: "bin/rails db:prepare")).tap { |run| run.start && run.join }
    expect(causes).to eq([ [ :database, "not_empty" ], [ :database, "denied_admin" ], [ :database, "tls" ],
                           [ :database, "insecure" ], [ :database, nil ] ])
    expect([ failed.failed_step, failed.failure_cause, runner.tap { |run| run.start && run.join }.failure_cause ]).to eq([ :database, nil, nil ])
  end

  it "liste fermée des causes = exactement les clés database.status.* en FR, DE et EN" do
    locales = YAML.load_file(File.expand_path("../../../../lib/seuil/installer/locales.yml", __dir__))
    expect(%w[fr de en].map { |lang| locales.dig(lang, "database", "status").keys.sort })
      .to all(eq(Seuil::Installer::DatabaseCheck::MESSAGE_KEYS.sort))
  end

  it "s'arrête à la première commande en échec, sans marqueur" do
    run = runner(command: command(fail_on: "bin/rails db:prepare"))
    run.start
    run.join
    expect([ run.failed_step, calls.size, store.installed? ]).to eq([ :database, 1, false ])
  end

  it "refuse une seconde installation simultanée (verrou)" do
    run = runner
    store.with_lock { run.run }
    expect([ run.status, calls ]).to eq([ :failed, [] ])
  end

  it "lance réellement un processus enfant avec le tube des secrets sur le descripteur 3" do
    Dir.mktmpdir do |root|
      script = File.join(root, "fake")
      File.write(script, "#!/usr/bin/env ruby\nIO.open(3, 'w') { |io| io.write(%q({\"login\":\"a\",\"password\":\"#{'x' * 20}\",\"totp_uri\":\"o\",\"recovery_codes\":[]})) } if ARGV.include?('seuil:install')\n")
      File.chmod(0o755, script)
      FileUtils.mkdir_p(File.join(root, "bin"))
      File.symlink(script, File.join(root, "bin/rails"))
      run = described_class.new(store: store, settings: {}, install: install, root: root, check: ok_check)
      run.start
      run.join
      expect(run).to be_done
      expect(run.take_secrets!["password"]).to eq("x" * 20)
    end
  end
end
