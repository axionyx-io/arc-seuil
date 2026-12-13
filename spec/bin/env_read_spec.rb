# frozen_string_literal: true

require "rails_helper"
require "open3"
require Rails.root.join("lib/seuil/env_file").to_s

# Exigences couvertes : V2-21, V2-22, SECU-05, DISP-05. Lecteur shell des fichiers de configuration de l'installation
# par l'assistant (docker/mysql/env_read.sh, Axionyx 13h50-13h51, revue de code 12h51) : /config/seuil.env et
# /migration/migration.env sont LUS COMME DONNÉES, jamais sourcés, par bin/community-backup, bin/community-restore
# (fichiers venus de l'archive) et le point d'entrée du service mysql. Aller-retour par le VRAI écrivain
# (Seuil::EnvFile) ; contre-épreuves en place : lecteur sans dé-échappement, et retour au « . seuil.env ».
RSpec.describe "docker/mysql/env_read.sh : configuration lue comme donnée", type: :task do
  let(:dir) { Pathname(Dir.mktmpdir("env-read")) }
  let(:reader) { Rails.root.join("docker/mysql/env_read.sh") }
  let(:witness) { dir.join("x") }
  let(:traps) do
    { "APOSTROPHE" => "a'b", "FINALE" => "fin'", "QUOTES" => %(un "deux" 'trois'), "DOLLAR" => "$(touch #{witness})$HOME",
      "BACKTICK" => "`touch #{witness}`", "SPACES" => " deux  espaces ", "HASH" => "#commentaire # pas un", "EQUALS" => "a=b==c",
      "BACKSLASH" => %q(a\b\\c\'d\\), "MIXED" => %q(x'\''y"$`\ #=), "LONG" => ("é'$`\\\" #=" * 30)[0, 200], "EMPTY" => "" }
  end

  after { FileUtils.rm_rf(dir) }

  def write_env(name, values)
    Seuil::EnvFile.write(dir.join(name).to_s, values, header: "Arc Seuil (essai)")
    dir.join(name)
  end

  def read(file, key, shell: "sh", script: reader)
    out, err, status = Open3.capture3(shell, "-c", '. "$0"; seuil_env_get "$1" <"$2"', script.to_s, key, file.to_s)
    [ status.exitstatus, out, err ]
  end

  it "aller-retour Seuil::EnvFile → lecteur, dans sh ET bash : égalité EXACTE pour chaque piège ; témoin jamais créé" do
    file = write_env("seuil.env", traps)
    expect(traps["LONG"].length).to eq(200)
    %w[sh bash].each do |shell|
      traps.each { |key, value| expect([ shell, key, read(file, key, shell: shell) ]).to eq([ shell, key, [ 0, value, "" ] ]) }
      expect(read(file, "ABSENTE", shell: shell)).to eq([ 0, "", "" ])
    end
    expect(Seuil::EnvFile.read(file.to_s)).to eq(traps) # même lecture que l'application
    expect(witness).not_to exist
  end

  it "contre-épreuve : le même lecteur SANS dé-échappement lit faux les valeurs à apostrophe" do
    mutant = dir.join("mutant.sh")
    mutant.write(reader.read.sub(%r{^\s*gsub\(/\\047\\\\\\047\\047/, "\\047", value\)\n}, ""))
    expect(mutant.read).not_to eq(reader.read)
    file = write_env("seuil.env", traps)
    wrong = traps.keys.reject { |key| read(file, key, script: mutant)[1] == traps[key] }
    expect(wrong).to match_array(%w[APOSTROPHE FINALE QUOTES MIXED LONG BACKSLASH])
  end

  it "la dernière ligne l'emporte ; une ligne de la clé hors grammaire (non citée, piégée) fait échouer, sans rien exécuter" do
    file = dir.join("seuil.env")
    file.write("DB_HOST='un'\nDB_HOST='deux'\nAUTRE=$(touch #{witness})\nPIEGE=$(touch #{witness})\nCOUPE='a'b'\n")
    expect(read(file, "DB_HOST")).to eq([ 0, "deux", "" ])
    expect(read(file, "PIEGE")[0..1]).to eq([ 3, "" ])
    expect(read(file, "COUPE")[0..1]).to eq([ 3, "" ])
    expect(read(file, "db_host")[0]).to eq(2)
    expect(witness).not_to exist
  end

  describe "seuil_mysql_exec_admin (bin/community-backup, bin/community-restore)" do
    let(:cfg) { write_env("seuil.env", "DB_HOST" => "$(touch #{witness})", "DB_PORT" => "3306", "SEUIL_DATABASE_ADMIN_USER" => "adm'in") }
    let(:mig) { write_env("migration.env", "SEUIL_DATABASE_ADMIN_PASSWORD" => traps["MIXED"], "MYSQL_ROOT_PASSWORD" => "`touch #{witness}`") }
    let(:fake) { dir.join("fake-mysql").tap { |f| f.write(%(#!/bin/sh\nprintf '%s\\n' "MYSQL_PWD=$MYSQL_PWD" "$@"\n)) && f.chmod(0o755) } }

    def exec_admin(cfg, mig, function: nil)
      script = function ? dir.join("reader.sh").tap { |f| f.write(reader.read + function) } : reader
      Open3.capture3("sh", "-c", '. "$0"; seuil_mysql_exec_admin "$@"', script.to_s, cfg.to_s, mig.to_s, fake.to_s, "--opt", "x y")
    end


    it "valeurs PIÉGÉES (DB_HOST, compte, mot de passe) passées telles quelles ; mot de passe par MYSQL_PWD ; témoin jamais créé" do
      out, err, status = exec_admin(cfg, mig)
      expect([ status.exitstatus, err ]).to eq([ 0, "" ])
      expect(out.lines.map(&:chomp)).to eq([ "MYSQL_PWD=#{traps['MIXED']}", "-h$(touch #{witness})", "-P3306", "-uadm'in", "--opt", "x y" ])
      expect(witness).not_to exist
    end

    it "contre-épreuve : la lecture d'AVANT (. seuil.env ; . migration.env) exécute le piège (ce test deviendrait rouge)" do
      sourcing = <<~'SH'
        seuil_mysql_exec_admin() {
          . "$1"; . "$2"; prog=$3; shift 3
          MYSQL_PWD="$SEUIL_DATABASE_ADMIN_PASSWORD"; export MYSQL_PWD
          exec "$prog" -h"$DB_HOST" -P"$DB_PORT" -u"$SEUIL_DATABASE_ADMIN_USER" "$@"
        }
      SH
      trapped = dir.join("trap.env")
      trapped.write("DB_HOST=$(touch #{witness})\nDB_PORT='3306'\nSEUIL_DATABASE_ADMIN_USER='a'\n")
      exec_admin(trapped, mig, function: sourcing)
      expect(witness).to exist
      FileUtils.rm_f(witness)
      _, err, status = exec_admin(trapped, mig)
      expect([ status.exitstatus, err ]).to eq([ 1, "ligne illisible dans le fichier de configuration (DB_HOST)\n" ])
      expect(witness).not_to exist
    end

    it "les deux scripts passent par seuil_mysql_exec_admin et config_get / env_get par seuil_env_get ; aucun « . » de configuration" do
      backup = Rails.root.join("bin/community-backup").read
      restore = Rails.root.join("bin/community-restore").read
      expect(backup).to include("seuil_mysql_exec_admin /config/seuil.env /migration/migration.env \"$@\"",
                                'seuil_env_get "$1" </config/seuil.env')
      expect(restore).to include("seuil_mysql_exec_admin /config/seuil.env /migration/migration.env mysql \"$@\"",
                                 'printf \'%s\n\' "$config_env" | seuil_env_get "$1"')
      [ backup, restore, Rails.root.join("compose.community.yaml").read ].each do |text|
        expect(text).not_to match(%r{\.\s+/(config|migration)/|set -a})
      end
    end
  end

  describe "point d'entrée du service mysql (docker/mysql/entrypoint.sh)" do
    let(:entrypoint) { Rails.root.join("docker/mysql/entrypoint.sh") }

    def run_entrypoint(script = entrypoint)
      # Environnement VIDE (le conteneur de test porte déjà SECRET_KEY_BASE…) : seul ce que le point d'entrée exporte.
      env = { "PATH" => ENV.fetch("PATH"), "SEUIL_ENV_READ" => reader.to_s, "SEUIL_CONFIG_DIR" => dir.join("config").to_s, "SEUIL_MIGRATION_DIR" => dir.join("migration").to_s }
      Open3.capture3(env, "bash", script.to_s, "env", unsetenv_others: true)
    end

    before do
      FileUtils.mkdir_p([ dir.join("config"), dir.join("migration") ])
      Seuil::EnvFile.write(dir.join("config/seuil.env").to_s, { "SEUIL_DATABASE_USER" => "seuil", "SEUIL_DATABASE_PASSWORD" => traps["MIXED"],
                                                                  "SEUIL_DATABASE_ADMIN_USER" => "seuil_admin", "SECRET_KEY_BASE" => "$(touch #{witness})" })
      Seuil::EnvFile.write(dir.join("migration/migration.env").to_s, { "MYSQL_ROOT_PASSWORD" => traps["FINALE"],
                                                                        "SEUIL_DATABASE_ADMIN_PASSWORD" => traps["LONG"] })
    end

    it "exporte EXACTEMENT les 5 variables de l'image mysql et d'init.sh, rien d'autre de seuil.env ; témoin jamais créé" do
      out, err, status = run_entrypoint
      expect([ status.exitstatus, err ]).to eq([ 0, "" ])
      env = out.lines.map(&:chomp).filter_map { |line| line.split("=", 2) if line.match?(/\A(MYSQL_|SEUIL_DATABASE_|SECRET_KEY_BASE)/) }.to_h
      expect(env).to eq("MYSQL_ROOT_PASSWORD" => traps["FINALE"], "SEUIL_DATABASE_ADMIN_PASSWORD" => traps["LONG"],
                        "SEUIL_DATABASE_USER" => "seuil", "SEUIL_DATABASE_PASSWORD" => traps["MIXED"], "SEUIL_DATABASE_ADMIN_USER" => "seuil_admin")
      expect(witness).not_to exist
    end

    it "contre-épreuve : le point d'entrée d'AVANT (set -a ; . seuil.env) exécute une ligne piégée ; le nouveau refuse" do
      File.open(dir.join("config/seuil.env"), "a") { |f| f.write("SEUIL_DATABASE_USER=$(touch #{witness})\n") }
      old = dir.join("old-entrypoint.sh")
      old.write(%(set -a; . "$SEUIL_CONFIG_DIR/seuil.env"; . "$SEUIL_MIGRATION_DIR/migration.env"; set +a; exec "$@"\n))
      run_entrypoint(old)
      expect(witness).to exist
      FileUtils.rm_f(witness)
      _, err, status = run_entrypoint
      expect([ status.exitstatus, err ]).to eq([ 1, "ligne illisible dans le fichier de configuration (SEUIL_DATABASE_USER)\n" ])
      expect(witness).not_to exist
    end

    it "réserve a (revue de code 13h01) : clé absente de migration.env non exportée, sans arrêt (redémarrage sur un volume existant)" do
      Seuil::EnvFile.write(dir.join("migration/migration.env").to_s, { "MYSQL_ROOT_PASSWORD" => "r" * 40 })
      out, err, status = run_entrypoint
      expect([ status.exitstatus, err ]).to eq([ 0, "" ])
      expect(out.lines.grep(/\ASEUIL_DATABASE_ADMIN_PASSWORD=/)).to be_empty
      expect(out.lines).to include("MYSQL_ROOT_PASSWORD=#{'r' * 40}\n")
    end

    it "compose.community.yaml : mysql démarre par ce point d'entrée, monté en lecture seule avec le lecteur" do
      mysql = YAML.safe_load(Rails.root.join("compose.community.yaml").read, aliases: true).dig("services", "mysql")
      expect(mysql.slice("entrypoint", "command")).to eq("entrypoint" => [ "bash", "/usr/local/bin/seuil-mysql-entrypoint.sh" ],
                                                         "command" => [ "docker-entrypoint.sh", "mysqld", "--mysql-native-password=OFF" ])
      expect(mysql["volumes"]).to include("./docker/mysql/entrypoint.sh:/usr/local/bin/seuil-mysql-entrypoint.sh:ro",
                                          "./docker/mysql/env_read.sh:/usr/local/lib/seuil/env_read.sh:ro")
    end
  end
end
