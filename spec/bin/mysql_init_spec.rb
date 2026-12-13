# frozen_string_literal: true

require "rails_helper"
require "open3"
require "securerandom"

# Exigences couvertes : V2-21, V2-22, SECU-05. docker/mysql/init.sh (revue de code 13h01, Axionyx 14h01) : comptes de
# l'ADR-0006 créés par root avec des mots de passe SAISIS (base externe) ou venus d'une ARCHIVE ; jamais interpolés bruts
# dans le SQL. Exécuté pour de vrai contre le MySQL 8.4.11 de la pile de test (root), puis connexion de chaque compte
# avec son mot de passe EXACT. Contre-épreuve en place : l'init.sh d'avant (interpolation brute) échoue.
RSpec.describe "docker/mysql/init.sh : comptes MySQL avec des mots de passe quelconques", type: :task do
  let(:dir) { Pathname(Dir.mktmpdir("mysql-init")) }
  let(:host) { ENV.fetch("DB_HOST", "mysql") }
  let(:root_pw) { ENV.fetch("MYSQL_ROOT_PASSWORD") }
  let(:mysql) { `sh -c 'command -v mysql'`.chomp }
  let(:tag) { SecureRandom.hex(4) }
  let(:app_user) { "t_app_#{tag}" }
  let(:admin_user) { "t_adm_#{tag}" }
  let(:injected) { "t_inj_#{tag}" }
  # Apostrophe, antislash, $, backtick, #, guillemet, espace ; finale en antislash et en apostrophe. Le second porte une
  # injection INOFFENSIVE (compte témoin sans droit) qui ne doit JAMAIS aboutir avec l'init.sh corrigé. Règle d'Axionyx
  # (10/12 14h08, après une 1re version « DROP USER root » qui a réellement supprimé root@'%' du MySQL de test local,
  # rétabli) : aucune charge destructrice, et aucune contre-épreuve qui EXÉCUTE une injection hors d'un dind jetable
  # (démonstration de l'injection : essai d'installation en conteneurs, en dind).
  let(:app_pw) { %q(a'b\c $(touch x) `id` #"d" \' éü😀 e\\) } # multi-octet (revue de code 13h09) : é, ü, emoji
  let(:admin_pw) { %(x'; CREATE USER IF NOT EXISTS '#{injected}'@'%' IDENTIFIED BY 'temoin-sans-droit-0123456789'; -- " $HOME ` # fin') }

  # mysql de la pile de test : même client pour init.sh (wrapper -h) et pour les connexions vérifiées.
  def wrapper(init_command: nil)
    dir.join("bin").mkpath
    extra = init_command ? %( "--init-command=#{init_command}") : ""
    dir.join("bin/mysql").write(%(#!/bin/sh\nexec #{mysql} -h#{host}#{extra} "$@"\n))
    dir.join("bin/mysql").chmod(0o755)
  end

  def run_init(script = Rails.root.join("docker/mysql/init.sh"), users: [ app_user, admin_user ], init_command: nil, passwords: [ app_pw, admin_pw ])
    wrapper(init_command: init_command)
    env = { "PATH" => "#{dir.join('bin')}:#{ENV.fetch('PATH')}", "MYSQL_ROOT_PASSWORD" => root_pw, "MYSQL_PWD" => nil,
            "SEUIL_DATABASE_USER" => users[0], "SEUIL_DATABASE_PASSWORD" => passwords[0],
            "SEUIL_DATABASE_ADMIN_USER" => users[1], "SEUIL_DATABASE_ADMIN_PASSWORD" => passwords[1] }
    Open3.capture3(env, "bash", script.to_s, chdir: dir.to_s)
  end

  def connect(user, password, sql = "SELECT CURRENT_USER()")
    Open3.capture3({ "MYSQL_PWD" => password }, mysql, "-h#{host}", "-u#{user}", "-N", "-B", "-e", sql)
  end

  def root_sql(sql) = Open3.capture3({ "MYSQL_PWD" => root_pw }, mysql, "-h#{host}", "-uroot", "-N", "-B", "-e", sql)

  after do
    root_sql("DROP USER IF EXISTS '#{app_user}'@'%', '#{admin_user}'@'%', '#{injected}'@'%'") # noms générés ici
    FileUtils.rm_rf(dir)
  end

  it "crée les deux comptes ; chacun se connecte avec son mot de passe EXACT ; droits de l'ADR-0006 ; rien exécuté" do
    expect(root_sql("SELECT @@GLOBAL.sql_mode")) # mesuré : NO_BACKSLASH_ESCAPES absent
      .to match([ satisfy { |m| !m.empty? && !m.include?("NO_BACKSLASH_ESCAPES") }, "", have_attributes(success?: true) ])
    out, err, status = run_init
    expect([ status.exitstatus, err ]).to eq([ 0, "" ])
    expect(out).to eq("comptes MySQL : #{admin_user} (DDL), #{app_user} (DML seulement)\n")
    expect(connect(app_user, app_pw).first).to eq("#{app_user}@%\n")
    expect(connect(admin_user, admin_pw).first).to eq("#{admin_user}@%\n")
    expect(connect(app_user, "#{app_pw}x")[2].exitstatus).not_to eq(0) # le mot de passe compte, pas seulement le compte
    expect(root_sql("SELECT COUNT(*) FROM mysql.user WHERE user = '#{injected}'")).to match([ "0\n", "", have_attributes(success?: true) ])
    expect(dir.join("x")).not_to exist
  end

  it "longueurs en caractères ET en octets : 200 car. / 256 octets acceptés (connexion exacte) ; 201 car. ou 257 octets refusés" do
    refused = [ 1, "mot de passe MySQL refusé (1 à 200 caractères, 256 octets au plus, sans caractère de contrôle)\n" ]
    full = "é" * 56 + "a" * 144 # 200 caractères, 256 octets : la limite de MySQL 8.4.11 (mesurée), atteinte
    expect([ full.length, full.bytesize ]).to eq([ 200, 256 ])
    _, err, status = run_init(passwords: [ app_pw, full ])
    expect([ status.exitstatus, err, connect(admin_user, full).first ]).to eq([ 0, "", "#{admin_user}@%\n" ])
    expect(run_init(passwords: [ app_pw, "#{full}a" ]).values_at(1, 2).then { |e, s| [ s.exitstatus, e ] }).to eq(refused)
    expect(run_init(passwords: [ app_pw, "é😀" * 43 ]).values_at(1, 2).then { |e, s| [ s.exitstatus, e ] }).to eq(refused) # 86 car., 258 o.
  end

  it "compte applicatif : droits DML seulement (ADR-0006) ; init.sh rejouable sur des comptes existants" do
    run_init
    _, err2, status2 = run_init # rejouable (bin/setup sur un volume existant)
    expect([ status2.exitstatus, err2 ]).to eq([ 0, "" ])
    expect(connect(app_user, app_pw).first).to eq("#{app_user}@%\n")
    # Sortie -B : l'antislash de `seuil\_%` y est doublé.
    expect(connect(app_user, app_pw, "SHOW GRANTS").first.lines)
      .to eq([ "GRANT USAGE ON *.* TO `#{app_user}`@`%`\n", "GRANT SELECT, INSERT, UPDATE, DELETE ON `seuil\\\\_%`.* TO `#{app_user}`@`%`\n" ])
  end

  it "contre-épreuve : l'init.sh d'avant (interpolation brute) échoue sur une simple apostrophe (sans injection)" do
    old = dir.join("old-init.sh")
    old.write(<<~'SH')
      set -euo pipefail
      mysql -uroot -p"${MYSQL_ROOT_PASSWORD}" <<SQL
      CREATE USER IF NOT EXISTS '${SEUIL_DATABASE_ADMIN_USER}'@'%' IDENTIFIED BY '${SEUIL_DATABASE_ADMIN_PASSWORD}';
      ALTER USER '${SEUIL_DATABASE_ADMIN_USER}'@'%' IDENTIFIED BY '${SEUIL_DATABASE_ADMIN_PASSWORD}';
      CREATE USER IF NOT EXISTS '${SEUIL_DATABASE_USER}'@'%' IDENTIFIED BY '${SEUIL_DATABASE_PASSWORD}';
      ALTER USER '${SEUIL_DATABASE_USER}'@'%' IDENTIFIED BY '${SEUIL_DATABASE_PASSWORD}';
      SQL
    SH
    quote_only = "mot de passe d'essai sans instruction 0123"
    _, err, status = run_init(old, passwords: [ "#{quote_only}-app", quote_only ])
    expect([ status.success?, err[/ERROR 1064/] ]).to eq([ false, "ERROR 1064" ])
    expect(connect(admin_user, quote_only)[2].success?).to be(false)
    _, err, status = run_init(passwords: [ "#{quote_only}-app", quote_only ]) # le corrigé, mêmes valeurs
    expect([ status.exitstatus, err, connect(admin_user, quote_only).first ]).to eq([ 0, "", "#{admin_user}@%\n" ])
  end

  it "refuse un nom de compte hors du jeu de l'assistant, et un sql_mode NO_BACKSLASH_ESCAPES, sans rien créer" do
    _, err, status = run_init(users: [ "a'b", admin_user ])
    expect([ status.exitstatus, err ]).to eq([ 1, "nom de compte MySQL refusé (lettres, chiffres, _ . - ; 32 au plus)\n" ])
    _, err, status = run_init(init_command: "SET SESSION sql_mode = CONCAT(@@SESSION.sql_mode, ',NO_BACKSLASH_ESCAPES')")
    expect(status.exitstatus).to eq(1)
    expect(err).to eq("sql_mode contient NO_BACKSLASH_ESCAPES : échappement des mots de passe non garanti, comptes NON créés\n")
    expect(root_sql("SELECT COUNT(*) FROM mysql.user WHERE user IN ('#{app_user}', '#{admin_user}')").first).to eq("0\n")
  end
end
