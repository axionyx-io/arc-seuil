# frozen_string_literal: true

require "rails_helper"
require "open3"

# DISP-05, G5 b13 (M1, L1) : bin/restore --check-only refuse toute archive qui n'est pas une sauvegarde authentique et
# conforme, AVANT la moindre modification. Le script tourne dans une racine temporaire (copie de bin/restore et d'un
# .env de démonstration) avec age et ssh-keygen de l'image ; les archives sont construites ici comme bin/backup les
# produit, puis altérées une à une.
RSpec.describe "bin/restore : contrôle des archives (DISP-05)", type: :task do
  KEYS = %w[SECRET_KEY_BASE ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY
            ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT SEUIL_FILE_ENCRYPTION_KEY].freeze # rubocop:disable RSpec/LeakyConstantDeclaration
  DUMP = <<~SQL # rubocop:disable RSpec/LeakyConstantDeclaration
    -- MySQL dump 10.13
    /*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
    CREATE DATABASE /*!32312 IF NOT EXISTS*/ `seuil_development` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */;
    USE `seuil_development`;
    DROP TABLE IF EXISTS `tenants`;
    CREATE TABLE `tenants` (
      `id` bigint NOT NULL AUTO_INCREMENT,
      `source` varchar(20) DEFAULT NULL,
      PRIMARY KEY (`id`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
    INSERT INTO `tenants` VALUES (1,'GRANT ALL ON *.* TO x; system rm -rf /');
    CREATE DATABASE /*!32312 IF NOT EXISTS*/ `seuil_development_queue` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */;
    USE `seuil_development_queue`;
    -- Dump completed on 2026-10-24  3:00:00
  SQL

  let(:dir) { Pathname(Dir.mktmpdir("restore-guard")) }
  let(:root) { dir.join("root") }
  let(:keys) { dir.join("keys") }

  after { FileUtils.rm_rf(dir) }

  def sh!(*cmd, stdin: nil)
    out, status = Open3.capture2e(*cmd, stdin_data: stdin)
    raise "#{cmd.join(' ')} : #{out}" unless status.success?

    out
  end

  def env_text(overrides = {})
    KEYS.to_h { |k| [ k, SecureRandom.alphanumeric(40) ] }.merge(overrides).map { |k, v| "#{k}=#{v}\n" }.join
  end

  before do
    FileUtils.mkdir_p([ root.join("bin"), keys ])
    FileUtils.mkdir_p(root.join("lib/seuil"))
    FileUtils.cp(Rails.root.join("bin/restore"), root.join("bin/restore"))
    FileUtils.mkdir_p(root.join("docker/mysql"))
    %w[lib/seuil/dump_check.rb lib/seuil/backup_common.sh docker/mysql/env_read.sh].each { |f| FileUtils.cp(Rails.root.join(f), root.join(f)) }
    File.write(root.join(".env"), "SEUIL_DATABASE_USER=seuil\n#{env_text}")
    sh!("age-keygen", "-o", keys.join("age.txt").to_s)
    File.chmod(0o600, keys.join("age.txt"))
    sh!("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "seuil-backup", "-f", keys.join("sign").to_s)
    sh!("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "autre", "-f", keys.join("other").to_s)
  end

  # Construit une archive comme bin/backup ; le bloc peut altérer les fichiers du lot avant le manifeste.
  def archive!(name = "a", sign_with: "sign", files: nil, env: env_text, sql: DUMP, storage: nil)
    stage = dir.join("stage-#{name}")
    FileUtils.mkdir_p(stage.join("storage/ab"))
    File.write(stage.join("storage/ab/blob"), "chiffré")
    File.write(stage.join("database.sql"), sql)
    File.write(stage.join("env"), env)
    storage ? storage.call(stage) : sh!("tar", "-C", stage.to_s, "-cf", stage.join("storage.tar").to_s, "storage")
    digests = %w[database.sql storage.tar env].map { |f| "sha256 #{f} #{Digest::SHA256.file(stage.join(f)).hexdigest}" }
    File.write(stage.join("manifest.txt"), ([ "arc-seuil-backup 1", "created_at 20261024T010000Z", "commit abc1234",
                                              "database seuil_development seuil_development_queue" ] + digests).join("\n") + "\n")
    yield stage if block_given?
    payload = sh!("tar", "-C", stage.to_s, "-cf", "-", *(files || %w[manifest.txt database.sql storage.tar env]))
    archive = dir.join("#{name}.tar.age")
    recipient = File.read(keys.join("age.txt"))[/age1[0-9a-z]+/]
    sh!("age", "-r", recipient, "-o", archive.to_s, stdin: payload)
    sh!("ssh-keygen", "-Y", "sign", "-q", "-f", keys.join(sign_with).to_s, "-n", "seuil-backup", archive.to_s) if sign_with
    archive
  end

  def check(archive, signer: "sign.pub", path: ENV.fetch("PATH"))
    out, status = Open3.capture2e({ "PATH" => path }, root.join("bin/restore").to_s, archive.to_s,
                                  "--identity", keys.join("age.txt").to_s, "--signer", keys.join(signer).to_s, "--check-only")
    [ status.exitstatus, out ]
  end

  # Famille de l'essai d'installation en conteneurs du 10/12 (Axionyx 08h58 (B)) : serveur sans age, ssh-keygen, ruby ni image → refus qui dit
  # quoi construire, AVANT la signature ; jamais « signature invalide » ni « clé age ? ».
  it "serveur sans outils ni image : refus « construisez-la d'abord », pas une signature ou une clé mise en cause" do
    archive = archive!
    out, status = Open3.capture2e({ "PATH" => bare_server_path(dir) }, root.join("bin/restore").to_s, archive.to_s,
                                  "--identity", keys.join("age.txt").to_s, "--signer", keys.join("sign.pub").to_s, "--check-only")
    expect([ status.exitstatus, out ]).to match([ 1, /ssh-keygen age ruby absent de l'hôte et image seuil-dev:local absente : construisez-la d'abord \(docker compose build web\), puis relancez/ ])
    expect(out).not_to match(/signature invalide|clé age|== Signature/)
    out, status = Open3.capture2e({ "PATH" => bare_server_path(dir.join("nodocker"), docker: :absent) }, root.join("bin/restore").to_s,
                                  archive.to_s, "--identity", keys.join("age.txt").to_s, "--signer", keys.join("sign.pub").to_s, "--check-only")
    expect([ status.exitstatus, out ]).to match([ 1, /ssh-keygen age ruby absent de l'hôte et docker introuvable : installez Docker/ ])
    # Revue de code 08h02 (1) : refus AVANT seuil_tmpdir (TMPDIR inexistant : un dossier de travail demandé d'abord ferait
    # échouer autrement, et rien n'est créé) ; (2) image surchargée : pas la commande de construction par défaut.
    tmp = dir.join("tmp-absent")
    out, status = Open3.capture2e({ "PATH" => bare_server_path(dir.join("other")), "TMPDIR" => tmp.to_s, "SEUIL_TOOL_IMAGE" => "registre.exemple.ch/outils:1" },
                                  root.join("bin/restore").to_s, archive.to_s, "--identity", keys.join("age.txt").to_s,
                                  "--signer", keys.join("sign.pub").to_s, "--check-only")
    expect([ status.exitstatus, out ]).to eq([ 1, "REFUS : ssh-keygen age ruby absent de l'hôte et image registre.exemple.ch/outils:1 absente : " \
                                                  "construisez ou récupérez cette image (SEUIL_TOOL_IMAGE), puis relancez\n" ])
    expect(tmp).not_to exist
  end

  it "accepte une sauvegarde authentique et cohérente sans rien modifier" do
    before_env = File.read(root.join(".env"))
    code, out = check(archive!)
    expect([ code, out ]).to match([ 0, /Contrôle réussi.*--created-at 20261024T010000Z --yes/m ])
    expect(File.read(root.join(".env"))).to eq(before_env)
    expect(root.join("storage")).not_to exist
  end

  it "exige la date de l'archive pour restaurer (--yes sans --created-at refusé avant tout contrôle)" do
    out, status = Open3.capture2e(root.join("bin/restore").to_s, archive!.to_s, "--identity", keys.join("age.txt").to_s,
                                  "--signer", keys.join("sign.pub").to_s, "--yes")
    expect([ status.exitstatus, out ]).to match([ 2, /--yes exige --created-at/ ])
  end

  it "refuse une restauration pendant une autre sauvegarde ou restauration de la même installation (flock privé)" do
    run_dir = dir.join("run")
    lock_dir = run_dir.join("seuil")
    FileUtils.mkdir_p(lock_dir)
    id = Open3.capture2("cksum", stdin_data: root.to_s).first.split.first
    File.open(lock_dir.join("backup-#{id}.lock"), File::CREAT | File::RDWR) do |held|
      held.flock(File::LOCK_EX)
      out, status = Open3.capture2e({ "XDG_RUNTIME_DIR" => run_dir.to_s }, root.join("bin/restore").to_s, archive!.to_s,
                                    "--identity", keys.join("age.txt").to_s, "--signer", keys.join("sign.pub").to_s,
                                    "--created-at", "20261024T010000Z", "--yes")
      expect([ status.exitstatus, out ]).to match([ 1, /déjà en cours/ ])
    end
    expect(File.stat(lock_dir).mode & 0o777).to eq(0o700)
  end

  it "refuse une archive sans signature, signée par une autre clé ou modifiée après signature" do
    unsigned = archive!("u", sign_with: nil)
    expect(check(unsigned)).to match([ 1, /signature absente/ ])
    expect(check(archive!("o", sign_with: "other"))).to match([ 1, /signature invalide/ ])
    tampered = archive!("t")
    File.open(tampered, "ab") { |f| f.write("x") }
    expect(check(tampered)).to match([ 1, /signature invalide/ ])
  end

  it "refuse une entrée en trop, un chemin qui sort de storage/ ou un lien dans storage.tar" do
    extra = archive!("e", files: %w[manifest.txt database.sql storage.tar env extra]) { |s| File.write(s.join("extra"), "x") }
    expect(check(extra)).to match([ 1, /contenu inattendu/ ])
    escape = archive!("s", storage: lambda { |s|
      FileUtils.mkdir_p(s.join("bin"))
      File.write(s.join("bin/setup"), "pwn")
      sh!("tar", "-C", s.to_s, "-cf", s.join("storage.tar").to_s, "storage", "bin/setup")
    })
    expect(check(escape)).to match([ 1, /hors de storage/ ])
    link = archive!("l", storage: lambda { |s|
      File.symlink("/etc/passwd", s.join("storage/ab/lien"))
      sh!("tar", "-C", s.to_s, "-cf", s.join("storage.tar").to_s, "storage")
    })
    expect(check(link)).to match([ 1, /lien ou fichier spécial/ ])
  end

  it "refuse une valeur de clé qui serait exécutée, et ne l'exécute jamais" do
    marker = dir.join("pwned")
    code, out = check(archive!(env: env_text("SECRET_KEY_BASE" => "x$(touch #{marker})")))
    expect([ code, out ]).to match([ 1, /SECRET_KEY_BASE absente ou de forme inattendue/ ])
    expect(marker).not_to exist
  end

  # Clients mysql, mariadb, mysqldump et docker remplacés par des témoins (Axionyx 14h09 (c)) : une ligne SQL piégée
  # de l'archive ne doit atteindre AUCUN client ; un appel laisserait une ligne dans calls.log.
  def trapped_clients_path
    bin = dir.join("trapped-bin").tap(&:mkpath)
    %w[mysql mariadb mysqldump docker].each do |name|
      # « docker compose … config » (lecture des montages, seuil_check_code_mount) n'atteint aucun client : non compté.
      skip_config = name == "docker" ? "case \" $* \" in *\" config \"*) exit 1 ;; esac\n" : ""
      bin.join(name).write(%(#!/bin/sh\n#{skip_config}echo "#{name} $*" >>#{dir.join('calls.log')}\nexit 1\n))
      bin.join(name).chmod(0o755)
    end
    "#{bin}:#{ENV.fetch('PATH')}"
  end

  it "refuse un SQL qui touche aux comptes, aux droits, à une autre base ou au client mysql" do
    # Témoin d'abord : une archive VALIDE atteint bien docker (contrôle de la base cible) ; le témoin sait voir un appel.
    check(archive!("ok"), path: trapped_clients_path)
    expect(dir.join("calls.log").read).to include("docker compose")
    dir.join("calls.log").delete
    { "GRANT ALL PRIVILEGES ON *.* TO 'x'@'%';" => /SQL refusé/, "/*!50001 CREATE USER 'x'@'%' */;" => /SQL refusé/,
      "\\! touch /tmp/pwn" => /SQL refusé/, "USE `mysql`;" => /SQL refusé/, "DROP DATABASE `seuil_production`;" => /SQL refusé/ }
      .each_with_index do |(line, message), i|
        sql = DUMP.sub("DROP TABLE IF EXISTS `tenants`;", "#{line}\nDROP TABLE IF EXISTS `tenants`;")
        expect(check(archive!("q#{i}", sql: sql), path: trapped_clients_path)).to match([ 1, message ]), line
      end
    expect(dir.join("calls.log")).not_to exist # aucune ligne n'a atteint un client mysql ni docker
  end

  it "refuse une clé age lisible par d'autres comptes et une base qui n'est pas celle de l'installation" do
    archive = archive!
    File.chmod(0o644, keys.join("age.txt"))
    expect(check(archive)).to match([ 1, /lisible par d'autres comptes/ ])
    File.chmod(0o600, keys.join("age.txt"))
    File.write(root.join(".env"), "SEUIL_DATABASE_NAME=seuil_production\n", mode: "a")
    expect(check(archive)).to match([ 1, /l'installation utilise seuil_production/ ])
  end

  # Installation (relecture2, 09/12) : bash sur musl (Alpine) et macOS refuse une borne {m,n} au-delà de RE_DUP_MAX
  # (255) ; la regex ne correspondait plus et toute clé bonne était dite « absente ». glibc l'accepte : contrôle écrit.
  it "n'écrit aucune borne de répétition au-delà de 255 dans bin/restore ni bin/community-restore" do
    bounds = %w[bin/restore bin/community-restore].flat_map do |script|
      Rails.root.join(script).read.scan(/\{(\d+)(?:,(\d+))?\}/).flatten.compact.map(&:to_i)
    end
    expect(bounds).not_to be_empty
    expect(bounds.max).to be <= 255
  end

  # Installation (09/12) : db:schema:load:cache levait ProtectedEnvironmentError sur la base production importée.
  it "lève la protection d'environnement sur le seul chargement des bases cache et cable" do
    %w[bin/restore bin/community-restore].each do |script|
      lines = Rails.root.join(script).read.lines.grep(/DISABLE_DATABASE_ENVIRONMENT_CHECK=1/).reject { |l| l.start_with?("#") }
      expect(lines.size).to eq(1), script
      expect(lines.first).to match(/db:schema:load:cache db:schema:load:cable|run_rails_unprotected\(\)/), script
    end
    # Revue de code 23h18 : la ligne de bin/restore par égalité exacte (une tâche ajoutée sur la même ligne rougit).
    expect(Rails.root.join("bin/restore").read.lines.grep(/DISABLE_DATABASE_ENVIRONMENT_CHECK=1/).reject { |l| l.start_with?("#") })
      .to eq([ "compose run --rm -T -e DISABLE_DATABASE_ENVIRONMENT_CHECK=1 web bin/rails db:schema:load:cache db:schema:load:cable >/dev/null\n" ])
    expect(Rails.root.join("bin/community-restore").read.scan(/^run_rails_unprotected .*$/))
      .to eq([ "run_rails_unprotected db:schema:load:cache db:schema:load:cable >/dev/null" ])
  end
end
