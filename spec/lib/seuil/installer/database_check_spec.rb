# frozen_string_literal: true

require "rails_helper"
require_relative "../../../../lib/seuil/installer/database_check"

# Exigences couvertes : V2-21, V2-22 (« Tester la connexion » de l'assistant), ADR-0006 (le compte applicatif
# n'a jamais de droit de structure). Contre le vrai MySQL de test : comptes applicatif et de migration de .env.
RSpec.describe Seuil::Installer::DatabaseCheck do
  let(:base) do
    { host: ENV.fetch("DB_HOST", "127.0.0.1"), port: ENV.fetch("DB_PORT", "3306"), name: "seuil_installcheck_#{SecureRandom.hex(3)}",
      app_user: ENV.fetch("SEUIL_DATABASE_USER", "seuil"), app_password: ENV.fetch("SEUIL_DATABASE_PASSWORD"),
      admin_user: ENV.fetch("SEUIL_DATABASE_ADMIN_USER", "seuil_admin"), admin_password: ENV.fetch("SEUIL_DATABASE_ADMIN_PASSWORD") }
  end

  def check(**overrides) = described_class.new(base.merge(overrides), timeout: 3).call

  it "accepte une base absente avec les deux comptes de l'ADR-0006" do
    expect(check.status).to eq(:ok)
  end

  it "refuse une base qui contient déjà des tables (installation existante ou interrompue)" do
    name = ActiveRecord::Base.connection.current_database
    expect(check(name: name).status).to eq(:not_empty)
  end

  it "refuse un compte applicatif doté de droits de structure" do
    expect(check(app_user: base[:admin_user], app_password: base[:admin_password]).status).to eq(:app_ddl)
  end

  it "refuse un compte de migration sans droit de création" do
    expect(check(admin_user: base[:app_user], admin_password: base[:app_password]).status).to eq(:admin_no_ddl)
  end

  it "dit quel compte est refusé, sans le texte du serveur" do
    expect(check(app_password: "faux").to_h).to eq(status: :denied, account: :app, detail: nil, code: 1045, retryable: false, cause: nil)
    expect(check(admin_password: "faux").to_h).to eq(status: :denied, account: :admin, detail: nil, code: 1045, retryable: false, cause: nil)
  end

  it "classe un serveur injoignable (port fermé : 2002 ou 2003, « pas encore prêt », réessayé par l'assistant)" do
    expect(check(port: "1").to_h.slice(:status, :code, :retryable)).to match(status: :unreachable, code: a_value_between(2002, 2003), retryable: true)
  end

  # Geste du 10/12 (Axionyx 09h52-09h54) : classement par Mysql2::Error#error_number ; seuls les codes « pas
  # encore prêt » (et l'erreur sans code : délai) réessaient ; identifiants, hôte inconnu et tout code inconnu, jamais.
  # G5 FINAL M2, connexion RÉELLE au MySQL 8.4 de test (certificats auto-générés) : « exiger » chiffre et réussit ;
  # « vérifier » par les certificats du système refuse ce certificat auto-signé : statut tls (2026), jamais réessayé.
  it "MySQL réel : exiger = connexion réussie ; vérifier (autorité du système) contre un certificat auto-signé = statut tls" do
    required = described_class.new(base.merge(tls: "required")).call
    verify = described_class.new(base.merge(tls: "verify", ssl_ca: "")).call
    expect([ required.status, verify.status, verify.code, verify.retry? ]).to eq([ :ok, :tls, 2026, false ])
  end

  # revue de code 10h43 (e) : un défaut de code (NameError, option refusée) garde le statut « injoignable », mais sa CLASSE va au
  # journal, sans message ni valeur ; une erreur Mysql2 n'y va pas.
  it "exception hors Mysql2 : classe au journal (sans message) ; erreur Mysql2 : rien au journal" do
    broken = Class.new { def self.new(**) = raise(NameError, "secret-dans-le-message") }
    expect { expect(described_class.new(base, client_class: broken).call.status).to eq(:unreachable) }
      .to output("[installer] test de connexion : exception NameError\n").to_stderr
    mysql = Class.new(StandardError) { def self.name = "Mysql2::Error::ConnectionError" }
    refused = Class.new { define_singleton_method(:new) { |**| raise mysql, "refus" } }
    expect { described_class.new(base, client_class: refused).call }.not_to output.to_stderr
  end

  # G5 FINAL M2 : mêmes options TLS que config/database.yml ; MySQL fourni et « désactivé » : aucune (mesuré : sans
  # ssl_mode, Mysql2/MariaDB Connector ne chiffre pas ; il ne prend pas ssl_mode :disabled).
  it "options TLS du test de connexion : exiger, vérifier (CA saisi ou du système), désactivé, MySQL fourni" do
    seen = []
    client = Class.new do
      define_singleton_method(:new) do |**options|
        seen << options.slice(:ssl_mode, :sslca)
        raise StandardError, "arrêt"
      end
    end
    [ { tls: "required" }, { tls: "verify", ssl_ca: "" }, { tls: "verify", ssl_ca: "/certs/ca.pem" }, { tls: "disabled" }, {} ].each do |tls|
      described_class.new(base.merge(tls), client_class: client).call
    end
    expect(seen).to eq([ { ssl_mode: :required }, { ssl_mode: :verify_identity, sslca: "/etc/ssl/certs/ca-certificates.crt" },
                         { ssl_mode: :verify_identity, sslca: "/certs/ca.pem" }, {}, {} ])
  end

  it "réessaie seulement 2002, 2003, 2006, 2013 et un délai sans code ; 2005, identifiants, code inconnu et autre erreur échouent" do
    verdict = lambda do |code|
      error = Class.new(StandardError) { define_method(:error_number) { code } }
      client = Class.new { define_singleton_method(:new) { |**| raise error, "refus" } }
      described_class.new(base, client_class: client).call.to_h.slice(:status, :retryable)
    end
    expect([ 2002, 2003, 2006, 2013 ].map { |code| verdict.call(code) }).to all(eq(status: :unreachable, retryable: true))
    expect([ 0, 2005, 9999 ].map { |code| verdict.call(code) }).to all(eq(status: :unreachable, retryable: false))
    expect(verdict.call(2026)).to eq(status: :tls, retryable: false) # erreur TLS : statut à part (G5 FINAL M2)
    expect(verdict.call(3159)).to eq(status: :insecure, retryable: false) # le serveur exige TLS
    expect([ 1044, 1045, 1698, 1251 ].map { |code| verdict.call(code) }).to all(eq(status: :denied, retryable: false))
    # Sans numéro : seul un délai réessaie ; une autre exception (programmation, encodage…) échoue aussitôt (revue de code 09h00).
    raising = ->(error) { described_class.new(base, client_class: Class.new { define_singleton_method(:new) { |**| raise error } }).call.retry? }
    timeout_error = Class.new(StandardError) { def self.name = "Mysql2::Error::ConnectTimeoutError" }
    expect([ raising.call(timeout_error), raising.call(Timeout::Error), raising.call(Errno::ETIMEDOUT),
             raising.call(Encoding::CompatibilityError), raising.call(NoMethodError) ]).to eq([ true, true, true, false, false ])
  end

  it "refuse MariaDB et MySQL 5.7" do
    instance = described_class.new(base)
    expect(instance.send(:version_ok?, "8.4.11")).to be(true)
    expect(instance.send(:version_ok?, "5.7.44")).to be(false)
    expect(instance.send(:version_ok?, "10.11.6-MariaDB")).to be(false)
  end
end
