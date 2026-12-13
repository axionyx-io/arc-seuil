# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/seuil/env_file").to_s
require "open3"

# Exigences couvertes : DISP-05, V2-21, V2-22 (installation par l'assistant : sauvegarde et restauration des
# volumes, arbitrage Axionyx du 09/12 19:04Z). bin/community-restore --check-only refuse toute archive qui n'est pas
# une sauvegarde authentique et conforme de bin/community-backup, AVANT la moindre écriture : mêmes contrôles que
# bin/restore (spec/bin/restore_guard_spec.rb), plus config.tar limité à config/seuil.env, config/installed et migration/migration.env. L'aller-
# retour réel (archive → volumes détruits → restauration → base et clés retrouvées) est joué par
# script/community/essai sur une pile compose.community.yaml (Docker requis).
RSpec.describe "bin/community-restore : contrôle des archives", type: :task do
  KEYS_COMMUNITY = %w[SECRET_KEY_BASE ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY
                      ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT SEUIL_FILE_ENCRYPTION_KEY MYSQL_ROOT_PASSWORD
                      SEUIL_DATABASE_PASSWORD SEUIL_DATABASE_ADMIN_PASSWORD].freeze # rubocop:disable RSpec/LeakyConstantDeclaration
  DUMP_COMMUNITY = <<~SQL # rubocop:disable RSpec/LeakyConstantDeclaration
    -- MySQL dump 10.13
    CREATE DATABASE /*!32312 IF NOT EXISTS*/ `seuil_production` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */;
    USE `seuil_production`;
    DROP TABLE IF EXISTS `tenants`;
    CREATE TABLE `tenants` (
      `id` bigint NOT NULL AUTO_INCREMENT,
      PRIMARY KEY (`id`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
    INSERT INTO `tenants` VALUES (1);
    CREATE DATABASE /*!32312 IF NOT EXISTS*/ `seuil_production_queue` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */;
    USE `seuil_production_queue`;
    -- Dump completed on 2026-12-09 21:00:00
  SQL

  let(:dir) { Pathname(Dir.mktmpdir("community-restore-guard")) }
  let(:root) { dir.join("root") }
  let(:keys) { dir.join("keys") }

  after { FileUtils.rm_rf(dir) }

  def sh!(*cmd, stdin: nil)
    out, status = Open3.capture2e(*cmd, stdin_data: stdin)
    raise "#{cmd.join(' ')} : #{out}" unless status.success?

    out
  end

  def config_env(overrides = {})
    values = KEYS_COMMUNITY.to_h { |k| [ k, SecureRandom.alphanumeric(48) ] }.merge("SEUIL_DATABASE_NAME" => "seuil_production", "DB_HOST" => "mysql").merge(overrides)
    Seuil::EnvFile.dump(values) # le VRAI écrivain (apostrophes échappées)
  end

  before do
    FileUtils.mkdir_p([ root.join("bin"), root.join("lib/seuil"), keys ])
    FileUtils.cp(Rails.root.join("bin/community-restore"), root.join("bin/community-restore"))
    FileUtils.mkdir_p(root.join("docker/mysql"))
    %w[lib/seuil/dump_check.rb lib/seuil/backup_common.sh docker/mysql/env_read.sh].each { |f| FileUtils.cp(Rails.root.join(f), root.join(f)) }
    sh!("age-keygen", "-o", keys.join("age.txt").to_s)
    File.chmod(0o600, keys.join("age.txt"))
    sh!("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "seuil-backup", "-f", keys.join("sign").to_s)
    sh!("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "autre", "-f", keys.join("other").to_s)
  end

  # Construit une archive comme bin/community-backup ; le bloc peut altérer le lot avant le manifeste.
  def archive!(name = "a", sign_with: "sign", files: nil, env: config_env, sql: DUMP_COMMUNITY, manifest: "arc-seuil-community-backup 1")
    stage = dir.join("stage-#{name}")
    FileUtils.mkdir_p([ stage.join("storage/ab"), stage.join("config"), stage.join("migration") ])
    File.write(stage.join("storage/ab/blob"), "chiffré")
    migration, app = env.lines.partition { |line| line.start_with?("MYSQL_ROOT_PASSWORD=", "SEUIL_DATABASE_ADMIN_PASSWORD=") }
    File.write(stage.join("config/seuil.env"), app.join) # ADR-0006 : le compte de migration dans son propre volume
    File.write(stage.join("migration/migration.env"), migration.join)
    File.write(stage.join("config/installed"), "2026-12-09T21:00:00Z\n")
    File.write(stage.join("database.sql"), sql)
    sh!("tar", "-C", stage.to_s, "-cf", stage.join("storage.tar").to_s, "storage")
    yield stage if block_given?
    sh!("tar", "-C", stage.to_s, "-cf", stage.join("config.tar").to_s, *Dir.chdir(stage) { Dir["{config,migration}/*"].sort }) unless stage.join("config.tar").exist?
    recipient = File.read(keys.join("age.txt"))[/age1[0-9a-z]+/]
    sh!("age", "-r", recipient, "-o", stage.join("config.tar.age").to_s, stage.join("config.tar").to_s) # chiffré à part (i-m6)
    digests = %w[database.sql storage.tar config.tar.age].map { |f| "sha256 #{f} #{Digest::SHA256.file(stage.join(f)).hexdigest}" }
    File.write(stage.join("manifest.txt"), ([ manifest, "created_at 20261209T210000Z", "commit abc1234",
                                              "database seuil_production seuil_production_queue" ] + digests).join("\n") + "\n")
    payload = sh!("tar", "-C", stage.to_s, "-cf", "-", *(files || %w[manifest.txt database.sql storage.tar config.tar.age]))
    archive = dir.join("#{name}.tar.age")
    sh!("age", "-r", recipient, "-o", archive.to_s, stdin: payload)
    sh!("ssh-keygen", "-Y", "sign", "-q", "-f", keys.join(sign_with).to_s, "-n", "seuil-backup", archive.to_s) if sign_with
    archive
  end

  def restore(archive, *extra, signer: "sign.pub", path: ENV.fetch("PATH"))
    out, status = Open3.capture2e({ "PATH" => path }, root.join("bin/community-restore").to_s, archive.to_s,
                                  "--identity", keys.join("age.txt").to_s, "--signer", keys.join(signer).to_s, *extra)
    [ status.exitstatus, out ]
  end

  def check(archive, **) = restore(archive, "--check-only", **)

  it "accepte une sauvegarde authentique et cohérente sans rien écrire" do
    before = Dir.children(root).sort
    code, out = check(archive!)
    expect([ code, out ]).to match([ 0, /Contrôle réussi.*--created-at 20261209T210000Z --yes/m ])
    expect(Dir.children(root).sort).to eq(before)
  end

  # Lot du 11/12, item 8 : DB_HOST choisit le conteneur de la base (mysql fourni ou migrate pour une base externe) ;
  # une archive sans DB_HOST (jamais produite par l'assistant) est refusée au contrôle, avant toute écriture.
  it "refuse une archive sans DB_HOST et accepte une base externe au contrôle" do
    expect(check(archive!("sanshote", env: config_env("DB_HOST" => "")))).to match([ 1, /REFUS : clé DB_HOST absente de la sauvegarde/ ])
    expect(check(archive!("externe", env: config_env("DB_HOST" => "db.acme.example")))).to match([ 0, /Contrôle réussi/ ])
  end

  # Essai d'installation en conteneurs du 10/12 (serveur neuf) : sans age ni ssh-keygen sur l'hôte et sans l'image, refus qui nomme la cause et la
  # commande, AVANT la signature ; jamais « signature invalide » ni « clé age ? ».
  it "serveur neuf sans outils ni image : refus « construisez-la d'abord », pas une signature ou une clé mise en cause" do
    archive = archive!
    bin = bare_server_path(dir)
    out, status = Open3.capture2e({ "PATH" => bin }, root.join("bin/community-restore").to_s, archive.to_s,
                                  "--identity", keys.join("age.txt").to_s, "--signer", keys.join("sign.pub").to_s, "--check-only")
    expect([ status.exitstatus, out ]).to match([ 1, /ssh-keygen age ruby absent de l'hôte et image arc-seuil-community:local absente : construisez-la d'abord \(docker compose -f compose.community.yaml build\), puis relancez/ ])
    expect(out).not_to match(/signature invalide|clé age|== Signature/)
    out, status = Open3.capture2e({ "PATH" => bare_server_path(dir.join("nodocker"), docker: :absent) }, root.join("bin/community-restore").to_s,
                                  archive.to_s, "--identity", keys.join("age.txt").to_s, "--signer", keys.join("sign.pub").to_s, "--check-only")
    expect([ status.exitstatus, out ]).to match([ 1, /ssh-keygen age ruby absent de l'hôte et docker introuvable : installez Docker/ ])
    # Revue de code 08h02 (1) : refus AVANT seuil_tmpdir (TMPDIR inexistant : un dossier de travail demandé d'abord ferait
    # échouer autrement, et rien n'est créé) ; (2) image surchargée : pas la commande de construction par défaut.
    tmp = dir.join("tmp-absent")
    out, status = Open3.capture2e({ "PATH" => bare_server_path(dir.join("other")), "TMPDIR" => tmp.to_s, "SEUIL_TOOL_IMAGE" => "registre.exemple.ch/outils:1" },
                                  root.join("bin/community-restore").to_s, archive.to_s, "--identity", keys.join("age.txt").to_s,
                                  "--signer", keys.join("sign.pub").to_s, "--check-only")
    expect([ status.exitstatus, out ]).to eq([ 1, "REFUS : ssh-keygen age ruby absent de l'hôte et image registre.exemple.ch/outils:1 absente : " \
                                                  "construisez ou récupérez cette image (SEUIL_TOOL_IMAGE), puis relancez\n" ])
    expect(tmp).not_to exist
  end

  it "exige --check-only ou --created-at avec --yes" do
    archive = archive!
    expect(restore(archive).first).to eq(2)
    expect(restore(archive, "--yes").first).to eq(2)
  end

  it "refuse une archive sans signature, signée par une autre clé, ou modifiée après signature" do
    expect(check(archive!("nosig", sign_with: nil))).to match([ 1, /signature absente/ ])
    expect(check(archive!("other", sign_with: "other"))).to match([ 1, /signature invalide/ ])
    tampered = archive!("t")
    File.open(tampered, "ab") { |f| f.write("x") }
    expect(check(tampered)).to match([ 1, /signature invalide/ ])
  end

  it "refuse une archive de bin/backup (voie manuelle) et une entrée en trop" do
    expect(check(archive!("manual", manifest: "arc-seuil-backup 1"))).to match([ 1, /manifeste inconnu/ ])
    extra = archive!("extra", files: %w[manifest.txt database.sql storage.tar config.tar.age manifest.txt])
    expect(check(extra)).to match([ 1, /contenu inattendu/ ])
  end

  it "refuse un config.tar qui pose autre chose que seuil.env, installed et migration.env, ou un lien" do
    other = archive!("cfg") do |stage|
      File.write(stage.join("config/autre"), "x")
    end
    expect(check(other)).to match([ 1, /config.tar : contenu inattendu/ ])
    link = archive!("lnk") do |stage|
      FileUtils.rm(stage.join("config/installed"))
      File.symlink("/etc/passwd", stage.join("config/installed"))
    end
    expect(check(link).first).to eq(1)
  end

  it "refuse une clé de forme inattendue (qui serait exécutée) et une base qui n'est pas celle de l'archive" do
    expect(check(archive!("k", env: config_env("SECRET_KEY_BASE" => "$(touch /tmp/pwned)abcdefghijklmnop")))).to match([ 1, /SECRET_KEY_BASE/ ])
    expect(check(archive!("db", env: config_env("SEUIL_DATABASE_NAME" => "seuil_autre")))).to match([ 1, /ne nomme pas la base/ ])
  end

  # Base externe (10/12, Axionyx 13h08) : DB_SSL_MODE et DB_SSL_CA de l'archive lus comme données ; valeur piégée
  # refusée au contrôle, avant toute écriture, et jamais exécutée ; valeurs de bin/seuil-config acceptées.
  it "DB_SSL_MODE / DB_SSL_CA de l'archive : piège refusé sans exécution ; required et verify_identity acceptés" do
    witness = dir.join("pwned")
    [ { "DB_SSL_MODE" => "$(touch #{witness})" }, { "DB_SSL_MODE" => "`touch #{witness}`" }, { "DB_SSL_MODE" => ";touch #{witness}" },
      { "DB_SSL_MODE" => "verify_identity", "DB_SSL_CA" => "$(touch #{witness})" }, { "DB_SSL_MODE" => "preferred" } ].each_with_index do |env, i|
      expect(check(archive!("tls#{i}", env: config_env(env)))).to match([ 1, /REFUS : DB_SSL_(MODE|CA) inattendu/ ])
    end
    expect(witness).not_to exist
    [ { "DB_SSL_MODE" => "required" }, { "DB_SSL_MODE" => "verify_identity", "DB_SSL_CA" => "/run/seuil/db-ca.pem" },
      { "DB_SSL_MODE" => "required", "DB_SSL_CA" => "/run/seuil/db-ca.pem" } ].each_with_index do |env, i|
      expect(check(archive!("ok#{i}", env: config_env(env)))).to match([ 0, /Contrôle réussi/ ])
    end
  end

  # Base externe : mots de passe des comptes MySQL saisis dans l'assistant (apostrophe, guillemet, $, `, espace, #, =, \)
  # acceptés tels quels ; ils étaient refusés avant (forme [A-Za-z0-9_-] exigée), et lus faux (apostrophe non dé-échappée).
  it "mots de passe MySQL saisis (caractères spéciaux, apostrophe finale, 32 et 200) : acceptés ; vide, 31, 201, contrôle : refusés" do
    special = %q(x'\''y"$(touch /tmp/pwned)`id` #=\ fin')
    env = config_env("SEUIL_DATABASE_PASSWORD" => special, "SEUIL_DATABASE_ADMIN_PASSWORD" => "#{special}2")
    expect(check(archive!("pw", env: env))).to match([ 0, /Contrôle réussi/ ])
    expect(check(archive!("pw32", env: config_env("SEUIL_DATABASE_PASSWORD" => "a' b#{'c' * 27}'", "SEUIL_DATABASE_ADMIN_PASSWORD" => "é' #{'d' * 197}")))).to match([ 0, /Contrôle réussi/ ])
    expect(check(archive!("pw0", env: config_env("SEUIL_DATABASE_ADMIN_PASSWORD" => "")))).to match([ 1, /SEUIL_DATABASE_ADMIN_PASSWORD/ ])
    expect(check(archive!("pw31", env: config_env("SEUIL_DATABASE_PASSWORD" => "a' b#{'c' * 26}'")))).to match([ 1, /SEUIL_DATABASE_PASSWORD/ ])
    expect(check(archive!("pw201", env: config_env("SEUIL_DATABASE_ADMIN_PASSWORD" => "e" * 201)))).to match([ 1, /SEUIL_DATABASE_ADMIN_PASSWORD/ ])
    expect(check(archive!("usr", env: config_env("SEUIL_DATABASE_ADMIN_USER" => "adm'in")))).to match([ 1, /SEUIL_DATABASE_ADMIN_USER/ ])
  end

  it "longueur des mots de passe MySQL en CARACTÈRES (locale UTF-8) et en octets (256, limite de MySQL 8.4.11)" do
    # Caractères (locale UTF-8), pas octets : 150 caractères, 250 octets acceptés ; 201 caractères ou 257 octets refusés.
    expect(check(archive!("pwu", env: config_env("SEUIL_DATABASE_PASSWORD" => "é' 😀#{'ü' * 96}#{'a' * 50}")))).to match([ 0, /Contrôle réussi/ ])
    expect(check(archive!("pwv", env: config_env("SEUIL_DATABASE_PASSWORD" => "a" * 201)))).to match([ 1, /SEUIL_DATABASE_PASSWORD/ ])
    expect(check(archive!("pww", env: config_env("SEUIL_DATABASE_PASSWORD" => "é" * 128 + "a")))).to match([ 1, /SEUIL_DATABASE_PASSWORD/ ])
    expect(check(archive!("pwt", env: config_env("SEUIL_DATABASE_PASSWORD" => "a\tb#{'c' * 40}")))).to match([ 1, /SEUIL_DATABASE_PASSWORD/ ])
  end

  # Clients mysql, mariadb, mysqldump et docker remplacés par des témoins (Axionyx 14h09 (c)) : une ligne SQL piégée
  # de l'archive ne doit atteindre AUCUN client ; un appel laisserait une ligne dans calls.log.
  def trapped_clients_path
    bin = dir.join("trapped-bin").tap(&:mkpath)
    %w[mysql mariadb mysqldump docker].each do |name|
      bin.join(name).write(%(#!/bin/sh\necho "#{name} $*" >>#{dir.join('calls.log')}\nexit 1\n)) # TOUT appel compté
      bin.join(name).chmod(0o755)
    end
    "#{bin}:#{ENV.fetch('PATH')}"
  end

  it "refuse un SQL hors de la liste blanche de bin/backup, sans qu'il atteigne un client mysql ni docker" do
    # Témoin d'abord : une archive VALIDE avec --yes atteint docker (1er appel : compose config, après la liste blanche) ;
    # les pièges, eux, s'arrêtent AVANT tout appel à docker.
    restore(archive!("ok"), "--created-at", "20261209T210000Z", "--yes", path: trapped_clients_path)
    expect(dir.join("calls.log").read).to include("docker ")
    dir.join("calls.log").delete
    [ "GRANT ALL ON *.* TO 'x'@'%';", "DROP DATABASE `seuil_production`;", "\\! touch /tmp/pwn" ].each_with_index do |line, i|
      sql = DUMP_COMMUNITY.sub("INSERT INTO `tenants` VALUES (1);", line)
      expect(restore(archive!("sql#{i}", sql: sql), "--created-at", "20261209T210000Z", "--yes", path: trapped_clients_path))
        .to match([ 1, /SQL refusé/ ]), line
    end
    expect(dir.join("calls.log")).not_to exist
  end

  # Lot du 11/12, item 15 (revue de code 06:44, Axionyx 07h46) : restauration sur un MySQL externe NEUF par défaut (journal binaire
  # actif, log_bin_trust_function_creators=0, compte de migration sans SUPER) : refus AVANT toute écriture, --check-only
  # compris, avec la cause et le remède ; base cible non vide refusée de même. docker remplacé par un témoin qui joue la
  # base externe (réponses de MySQL 8.4.11 par défaut, mesurées) et consigne CHAQUE appel ; aucune écriture = aucun
  # « compose … run … config » ni « compose run … migrate » ni volume créé.
  def external_docker_path(binlog:, grants: "GRANT USAGE ON *.* TO `seuil_admin`@`%`\nGRANT ALL PRIVILEGES ON `seuil\\_%`.* TO `seuil_admin`@`%`", tables: "0")
    bin = dir.join("external-bin").tap(&:mkpath)
    dir.join("grants.txt").write("#{grants}\n")
    state = dir.join("create-args.txt")
    bin.join("docker").write(<<~SH)
      #!/bin/bash
      echo "docker $*" >>#{dir.join('calls.log')}
      case "$*" in
        *" config --format json"*)
          echo '{"name":"essai","services":{"migrate":{"image":"arc-seuil-community:local","networks":{"default":null,"autre":null},"extra_hosts":["db.acme.example:10.9.8.7"],"volumes":[{"type":"volume","source":"seuil_config","target":"/config"},{"type":"bind","source":"/srv/ca/acme-db.pem","target":"/run/seuil/db-ca.pem","read_only":true}]}},"networks":{"default":{"name":"essai_default"},"autre":{"name":"autre_pile_reseau","external":true}}}' ;;
        *" config --images migrate") echo arc-seuil-community:local ;;
        "network inspect autre_pile_reseau") : ;;
        "network inspect "*) exit 1 ;;
        "image inspect"*) : ;;
        "create "*) printf '%s\n' "$*" >#{state}; echo cid-essai ;;
        "network connect "*) : ;;
        "start -ai cid-essai")
          cat >#{dir.join('stdin.txt')}
          [ -z "${SEUIL_ESSAI_PAUSE:-}" ] || sleep 30
          case "$(cat #{state})" in
            *log_bin_trust_function_creators*) #{binlog ? "printf '#{binlog}\\n'" : 'exit 1'} ;;
            *"SHOW GRANTS"*) cat #{dir.join('grants.txt')} ;;
            *information_schema.tables*) echo #{tables} ;;
            *) exit 1 ;;
          esac ;;
        "rm -f -v cid-essai") : ;;
        *) exit 1 ;;
      esac
    SH
    bin.join("docker").chmod(0o755)
    "#{bin}:#{ENV.fetch('PATH')}"
  end

  def external_archive(name) = archive!(name, env: config_env("DB_HOST" => "db.acme.example", "DB_PORT" => "3306"))
  # Écritures : compose run, création ou suppression de volume, up ; « volume ls » (lecture, contrôle de la pile) permis.
  def writes = dir.join("calls.log").read.lines.grep(/ run |volume (create|rm|prune)|compose.* (up|create)/)
  def preflight_containers = dir.join("calls.log").read.lines.grep(/^docker (create|rm -f) /).map { |l| l.split.first(3).join(" ") }

  it "base externe par défaut (journal binaire actif) : refus AVANT toute écriture, --check-only et --yes" do
    archive = external_archive("binlog")
    path = external_docker_path(binlog: "1\t0")
    expect(check(archive, path: path)).to match([ 1, /REFUS : le journal binaire de db\.acme\.example est actif.*log_bin_trust_function_creators=1.*SUPER.*rien n'est modifié/m ])
    expect(restore(archive, "--created-at", "20261209T210000Z", "--yes", path: path)).to match([ 1, /journal binaire .* est actif/ ])
    expect(writes).to eq([]) # ni compose run, ni volume (créé, listé ou supprimé)
    expect(preflight_containers.uniq).to eq([ "docker create -i", "docker rm -f" ])
  end

  it "contrôle préalable : image, réseaux existants et extra_hosts du service migrate, aucun volume ; configuration par l'entrée standard" do
    check(external_archive("stdin"), path: external_docker_path(binlog: "1\t0"))
    create = dir.join("create-args.txt").read
    expect(create).to start_with("create -i --entrypoint sh --add-host db.acme.example:10.9.8.7 " \
                                 "--mount type=bind,source=/srv/ca/acme-db.pem,target=/run/seuil/db-ca.pem,readonly " \
                                 "--network autre_pile_reseau arc-seuil-community:local -c ")
    expect(create).not_to match(/ -v | --volume|seuil_config|type=volume/) # l'autorité seule, liée : aucun volume
    expect(dir.join("calls.log").read).not_to include("network connect") # essai_default absent : pont par défaut, non relié
    password = dir.join("stdin.txt").read[/^SEUIL_DATABASE_ADMIN_PASSWORD=(.+)$/, 1].to_s.delete("'")
    expect(password.size).to be >= 32
    expect(dir.join("calls.log").read).not_to include(password)
  end

  it "témoins : variable à 1, ou SUPER global : contrôle réussi ; --yes passe à l'écriture" do
    archive = external_archive("trust")
    expect(check(archive, path: external_docker_path(binlog: "1\t1"))).to match([ 0, /triggers possibles ; base cible vide.*Contrôle réussi/m ])
    expect(check(archive, path: external_docker_path(binlog: "1\t0", grants: "GRANT SUPER ON *.* TO `seuil_admin`@`%`"))).to match([ 0, /Contrôle réussi/ ])
    expect(check(archive, path: external_docker_path(binlog: "0\t0"))).to match([ 0, /Contrôle réussi/ ])
    dir.join("calls.log").delete
    restore(archive, "--created-at", "20261209T210000Z", "--yes", path: external_docker_path(binlog: "1\t1"))
    expect(writes.first).to match(/compose .* run --rm --no-deps -T config /)
  end

  it "Ctrl-C pendant le contrôle préalable : le conteneur jetable est retiré, aucun volume touché" do
    archive = external_archive("ctrlc")
    path = external_docker_path(binlog: "1\t1")
    pid = Process.spawn({ "PATH" => path, "SEUIL_ESSAI_PAUSE" => "1" }, root.join("bin/community-restore").to_s, archive.to_s,
                        "--identity", keys.join("age.txt").to_s, "--signer", keys.join("sign.pub").to_s, "--check-only",
                        pgroup: true, out: File::NULL, err: File::NULL)
    200.times { break if dir.join("stdin.txt").exist?; sleep 0.1 }
    expect(dir.join("stdin.txt")).to exist
    Process.kill("INT", -pid)
    _, status = Process.wait2(pid)
    expect(status.exitstatus).to eq(130)
    expect(preflight_containers).to eq([ "docker create -i", "docker rm -f" ])
    expect(writes).to eq([])
  end

  it "base cible externe déjà remplie : refus avant toute écriture (la relance resterait possible)" do
    expect(restore(external_archive("plein"), "--created-at", "20261209T210000Z", "--yes", path: external_docker_path(binlog: "1\t1", tables: "12")))
      .to match([ 1, /la base cible seuil_production contient déjà 12 tables sur db\.acme\.example : rien n'est importé ni modifié/ ])
    expect(writes).to eq([])
  end

  it "base externe injoignable : --check-only le dit sans refuser ; --yes refuse sans rien écrire" do
    archive = external_archive("loin")
    path = external_docker_path(binlog: nil) # connexion refusée : le client sort en erreur
    expect(check(archive, path: path)).to match([ 0, /injoignable d'ici : journal binaire et base vide contrôlés au moment de restaurer.*Contrôle réussi/m ])
    expect(restore(archive, "--created-at", "20261209T210000Z", "--yes", path: path)).to match([ 1, /injoignable avec le compte de migration de l'archive.*rien n'est modifié/ ])
    expect(writes).to eq([])
  end

  it "refuse une clé age lisible par d'autres comptes" do
    File.chmod(0o640, keys.join("age.txt"))
    expect(check(archive!)).to match([ 1, /lisible par d'autres comptes/ ])
  end

  it "sauvegarde comme bin/backup : mêmes options de mysqldump, signature, chiffrement pour une clé publique" do
    backup = Rails.root.join("bin/community-backup").read
    flags = "--single-transaction --quick --skip-triggers --hex-blob --set-gtid-purged=OFF --no-tablespaces"
    expect(Rails.root.join("bin/backup").read).to include(flags)
    expect(backup).to include(flags, "ssh-keygen -Y sign", 'age -r "$recipient"', "config/seuil.env config/installed migration/migration.env")
    # Revue de code i-m6 : la configuration (secrets) passe du conteneur à age par un tube, jamais en clair sur l'hôte.
    expect(backup).to match(%r{tar -C / -cf - config/seuil.env config/installed migration/migration.env \|\n\s*seuil_tool age -r "\$recipient" >"\$stage/config.tar.age"})
    expect(backup).not_to include('>"$stage/config.tar"')
    expect(Rails.root.join("bin/community-restore").read).not_to match(/-o "?\$[a-z]+\/[a-z\/]*config\.tar"?\s|>"?\$[a-z\/]+config\.tar"?\s/)
    expect(backup + Rails.root.join("bin/community-restore").read).not_to match(/prune|down -v\s*$|--remove-orphans/)
  end
end
