# frozen_string_literal: true

require "rails_helper"
require_relative "../../../../lib/seuil/installer/database_check"

# Exigences couvertes : V2-21, V2-22, SECU-05 (journal d'audit en ajout seul par triggers). Lot du 11/12, item 15 :
# un MySQL 8.4 externe a le journal binaire ACTIF par défaut ; le compte de migration, sans SUPER, ne peut alors pas créer
# les triggers (ERROR 1419, mesuré le 11/12 sur mysql:8.4.11 : LOT1112_preuves/item15/mesure_1419.txt) sauf
# log_bin_trust_function_creators=1. L'écran 2 le dit AVANT l'installation (statut binlog_triggers), au lieu d'un échec
# sans cause à l'étape « Bases de données ».
# Connexions RÉELLES au MySQL de test (skip-log-bin, docker/mysql/my.cnf) ; seules les deux variables globales du
# journal binaire sont rendues par l'enveloppe (le serveur de test ne peut pas activer log_bin à chaud), et SHOW GRANTS
# peut l'être pour le cas SUPER. L'aller-retour réel sur un MySQL par défaut est joué par script/community/essai-base-externe.
RSpec.describe Seuil::Installer::DatabaseCheck do
  let(:base) do
    { host: ENV.fetch("DB_HOST", "127.0.0.1"), port: ENV.fetch("DB_PORT", "3306"), name: "seuil_installcheck_#{SecureRandom.hex(3)}",
      app_user: ENV.fetch("SEUIL_DATABASE_USER", "seuil"), app_password: ENV.fetch("SEUIL_DATABASE_PASSWORD"),
      admin_user: ENV.fetch("SEUIL_DATABASE_ADMIN_USER", "seuil_admin"), admin_password: ENV.fetch("SEUIL_DATABASE_ADMIN_PASSWORD") }
  end

  # Client Mysql2 réel ; la requête des variables du journal binaire et, si demandé, SHOW GRANTS du compte de migration
  # reçoivent les valeurs d'un serveur MySQL 8.4 par défaut.
  def client_with(log_bin:, trust:, admin_grants: nil)
    admin_user = base[:admin_user]
    Class.new(Mysql2::Client) do
      define_method(:query) do |sql, *rest|
        if sql.include?("log_bin_trust_function_creators")
          [ { "log_bin" => log_bin, "trust" => trust } ]
        elsif admin_grants && sql == "SHOW GRANTS" && query_options[:username] == admin_user
          admin_grants.map { |line| { "Grants" => line } }
        else
          super(sql, *rest)
        end
      end
    end
  end

  def check(**binlog) = described_class.new(base, client_class: client_with(**binlog), timeout: 3).call

  it "journal binaire actif, variable à 0, migration sans SUPER : refus binlog_triggers, jamais réessayé" do
    verdict = check(log_bin: 1, trust: 0)
    expect([ verdict.status, verdict.retry?, verdict.message_key ]).to eq([ :binlog_triggers, false, "binlog_triggers" ])
  end

  it "témoins : journal binaire coupé, ou variable à 1 : ok (mêmes comptes, même serveur)" do
    expect(check(log_bin: 0, trust: 0).status).to eq(:ok)
    expect(check(log_bin: 1, trust: 1).status).to eq(:ok)
  end

  it "SUPER global (accordé seul, ou dans la liste d'un GRANT ALL ON *.*) : ok ; SUPER sur une base seule n'existe pas" do
    super_grant = [ "GRANT SUPER ON *.* TO `seuil_admin`@`%`", "GRANT ALL PRIVILEGES ON `seuil\\_%`.* TO `seuil_admin`@`%`" ]
    expect(check(log_bin: 1, trust: 0, admin_grants: super_grant).status).to eq(:ok)
    all_global = [ "GRANT SELECT, INSERT, CREATE, DROP, SUPER, CREATE TEMPORARY TABLES ON *.* TO `seuil_admin`@`%`" ]
    expect(check(log_bin: 1, trust: 0, admin_grants: all_global).status).to eq(:ok)
    schema_only = [ "GRANT USAGE ON *.* TO `seuil_admin`@`%`", "GRANT ALL PRIVILEGES ON `seuil\\_%`.* TO `seuil_admin`@`%`" ]
    expect(check(log_bin: 1, trust: 0, admin_grants: schema_only).status).to eq(:binlog_triggers)
  end

  it "message clair en FR, DE et EN : la variable et SUPER nommés" do
    locales = YAML.load_file(Rails.root.join("lib/seuil/installer/locales.yml"))
    texts = %w[fr de en].map { |lang| locales.dig(lang, "database", "status", "binlog_triggers") }
    expect(texts).to all(include("log_bin_trust_function_creators=1").and(include("SUPER")))
    expect(described_class::MESSAGE_KEYS).to include("binlog_triggers")
  end
end
