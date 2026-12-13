# frozen_string_literal: true

require "rails_helper"
require "open3"
require "tmpdir"

# Exigences couvertes : V2-21, SECU-05. Constat LOW du 10/12 (Axionyx 15h04, revue de code 14h04) : Rails 8.1 passait le mot de
# passe du compte de migration en « --password=… » à mysql (db:schema:load) et mysqldump (db:schema:dump), donc
# lisible dans /proc/<pid>/cmdline. Ici : argv RÉEL des deux commandes, relu par un faux client placé dans PATH ;
# chargement réel par le client Oracle et cmdline relue pendant le chargement : essai d'installation en conteneurs.
require "seuil/mysql_cli_password"

RSpec.describe Seuil::MysqlCliPassword do
  # Le module s'installe avec les tâches rake (lib/tasks/mysql_cli_password.rake), jamais au démarrage de l'application :
  # le fichier est chargé ici tel quel (idempotent).
  before { load Rails.root.join("lib/tasks/mysql_cli_password.rake").to_s }

  let(:password) { "adm' mot de passe ü é #{SecureRandom.hex(8)}" }
  let(:db_config) do
    ActiveRecord::DatabaseConfigurations::HashConfig.new("test", "primary",
      { adapter: "mysql2", database: "seuil_x", username: "seuil_adm", password: password, host: "db.example", port: 3306, ssl_mode: "required" })
  end
  let(:tasks) { ActiveRecord::Tasks::MySQLDatabaseTasks.new(db_config) }
  let(:dir) { Pathname(Dir.mktmpdir) }

  around do |example|
    saved = ENV.to_h.slice("PATH", "MYSQL_PWD", "SEUIL_FAKE_OUT", "SEUIL_FAKE_RC")
    %w[mysql mysqldump].each do |cmd|
      dir.join(cmd).write(%(#!/bin/sh\n{ printf 'MYSQL_PWD=%s\\n' "${MYSQL_PWD-<absent>}"; for a in "$@"; do printf '%s\\n' "$a"; done; } >"$SEUIL_FAKE_OUT"\nexit "${SEUIL_FAKE_RC:-0}"\n))
      dir.join(cmd).chmod(0o755)
    end
    ENV["PATH"] = "#{dir}:#{ENV.fetch('PATH')}"
    ENV["SEUIL_FAKE_OUT"] = dir.join("argv").to_s
    example.run
  ensure
    %w[PATH MYSQL_PWD SEUIL_FAKE_OUT SEUIL_FAKE_RC].each { |k| saved.key?(k) ? ENV[k] = saved[k] : ENV.delete(k) }
    FileUtils.rm_rf(dir)
  end

  def recorded = dir.join("argv").read.lines.map(&:chomp)

  it "Rails produit bien « --password= » sans le module (témoin : sinon le module ne retire rien)" do
    expect(ActiveRecord::ConnectionAdapters::Mysql2Adapter.cli_args(db_config.configuration_hash)).to include("--password=#{password}")
  end

  # Canari de CI (revue de code 14h22 (ii)) : garde NON simulée, sur le Rails installé ; rougit à une montée de Rails qui change
  # ce que le module suppose.
  it "canari : la garde passe sur le Rails installé, et le .rake prépend le module" do
    expect(described_class.guard!).to be(true)
    expect(ActiveRecord::Tasks::MySQLDatabaseTasks.ancestors.first).to eq(described_class)
  end

  it "le serveur et les tâches de fond (application démarrée SANS les tâches rake) n'installent pas le module" do
    out, status = Open3.capture2e({ "RAILS_ENV" => "test" }, "bin/rails", "runner",
      'print defined?(Seuil::MysqlCliPassword) && ActiveRecord::Tasks::MySQLDatabaseTasks.ancestors.include?(Seuil::MysqlCliPassword) ? "installé" : "absent"')
    expect([ status.success?, out.lines.last ]).to eq([ true, "absent" ])
  end

  { structure_load: "mysql", structure_dump: "mysqldump" }.each do |method, cmd|
    it "#{method} : argv réel de #{cmd} sans le mot de passe, mot de passe EXACT par MYSQL_PWD, autres options gardées" do
      ENV.delete("MYSQL_PWD")
      tasks.public_send(method, dir.join("structure.sql").to_s, nil)
      env_line, *argv = recorded
      expect(env_line).to eq("MYSQL_PWD=#{password}")
      expect(argv).to include("--user=seuil_adm", "--host=db.example", "--port=3306", "--ssl-mode=required")
      expect(argv.grep(/password/i)).to eq([])
      expect(argv.grep(/#{Regexp.escape(password[-16..])}/)).to eq([])
      expect(ENV.key?("MYSQL_PWD")).to be(false)
    end
  end

  it "remet MYSQL_PWD à sa valeur antérieure, y compris quand la commande échoue" do
    ENV["MYSQL_PWD"] = "antérieure"
    ENV["SEUIL_FAKE_RC"] = "1"
    expect { tasks.structure_load(dir.join("structure.sql").to_s, nil) }.to raise_error(RuntimeError, /failed to execute/)
    expect(recorded.first).to eq("MYSQL_PWD=#{password}")
    expect(ENV.fetch("MYSQL_PWD")).to eq("antérieure")
  end

  it "sans mot de passe configuré, ne pose pas MYSQL_PWD" do
    config = ActiveRecord::DatabaseConfigurations::HashConfig.new("test", "primary", { adapter: "mysql2", database: "seuil_x", username: "u" })
    ENV.delete("MYSQL_PWD")
    ActiveRecord::Tasks::MySQLDatabaseTasks.new(config).structure_load(dir.join("structure.sql").to_s, nil)
    expect(recorded.first).to eq("MYSQL_PWD=<absent>")
  end

  describe ".guard! et .install! (garde en échec)" do
    let(:good_adapter) { ActiveRecord::ConnectionAdapters::Mysql2Adapter }
    let(:changed) { Class.new(ActiveRecord::Tasks::MySQLDatabaseTasks) { def structure_load(filename, extra_flags, other) = nil } }

    it "production : message sur la sortie d'erreur, module NON prépendu, aucune erreur (db:prepare continue)" do
      err = StringIO.new
      expect(described_class.install!(changed, good_adapter, production: true, err: err)).to be(false)
      expect(err.string).to include("Seuil::MysqlCliPassword NON installé", "structure_load", "--password=")
      expect(changed.ancestors.first).to eq(changed)
    end

    describe "Rails sans cli_args (NoMethodError dans la sonde, revue de code 14h26)" do
      let(:no_cli_args) { Class.new }
      # Tâches conformes (signatures et méthode privée) : seule la sonde de l'adaptateur échoue.
      let(:conforming) do
        Class.new(ActiveRecord::Tasks::MySQLDatabaseTasks) do
          def structure_load(filename, extra_flags) = nil
          def structure_dump(filename, extra_flags) = nil

          private

          def prepare_command_options = []
        end
      end

      it "production : message, module NON prépendu, aucune erreur" do
        err = StringIO.new
        expect(described_class.install!(conforming, no_cli_args, production: true, err: err)).to be(false)
        expect(conforming.ancestors.first).to eq(conforming)
        expect(err.string).to include("NON installé", "sonde impossible : NoMethodError")
      end

      it "hors production : IncompatibleRails levée" do
        expect { described_class.install!(conforming, no_cli_args, production: false) }
          .to raise_error(described_class::IncompatibleRails, /sonde impossible : NoMethodError/)
      end
    end

    it "production : une erreur hors de la garde (fichier de Rails retiré : LoadError) n'arrête rien non plus" do
      err = StringIO.new
      allow(described_class).to receive(:guard!).and_raise(LoadError, "cannot load such file -- active_record/connection_adapters/mysql2_adapter")
      expect(described_class.install!(changed, good_adapter, production: true, err: err)).to be(false)
      expect(err.string).to include("NON installé (LoadError")
    end

    it "hors production : erreur levée" do
      expect { described_class.install!(changed, good_adapter, production: false, err: StringIO.new) }
        .to raise_error(described_class::IncompatibleRails, /structure_load/)
    end

    it "échoue si une signature change" do
      expect { described_class.guard!(changed, good_adapter) }.to raise_error(described_class::IncompatibleRails, /structure_load/)
    end

    it "échoue si cli_args ne produit plus « --password= »" do
      adapter = Class.new { def self.cli_args(config) = [ "--user=#{config[:username]}" ] }
      expect { described_class.guard!(ActiveRecord::Tasks::MySQLDatabaseTasks, adapter) }
        .to raise_error(described_class::IncompatibleRails, /--password=/)
    end
  end
end
