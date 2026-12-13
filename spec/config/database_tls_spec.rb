# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-21, SECU-05. G5 FINAL M2 : migrate, web et jobs lisent DB_SSL_MODE/DB_SSL_CA par le MÊME
# config/database.yml ; absent = comme avant ; valeur inconnue = arrêt, jamais un repli silencieux en clair.
RSpec.describe "config/database.yml : chiffrement vers une base externe" do # rubocop:disable RSpec/DescribeClass
  def primary_config(env)
    saved = env.keys.index_with { |key| ENV.fetch(key, nil) }
    env.each { |key, value| ENV[key] = value }
    ActiveRecord::DatabaseConfigurations.new(Rails.application.config.database_configuration)
                                        .configs_for(env_name: Rails.env, name: "primary").configuration_hash
  ensure
    saved&.each { |key, value| ENV[key] = value }
  end

  it "sans DB_SSL_MODE : aucune option ; required ; verify_identity, CA fixe ou certificats du système ; vide ou inconnu : arrêt" do
    tls = ->(env) { primary_config({ "DB_SSL_MODE" => nil, "DB_SSL_CA" => nil }.merge(env)).slice(:ssl_mode, :sslca) }
    expect(tls.call({})).to eq({})
    expect(tls.call("DB_SSL_MODE" => "required")).to eq(ssl_mode: "required")
    expect(tls.call("DB_SSL_MODE" => "required", "DB_SSL_CA" => "/run/seuil/db-ca.pem")).to eq(ssl_mode: "required") # CA lu par verify_identity seul
    expect(tls.call("DB_SSL_MODE" => "verify_identity", "DB_SSL_CA" => "/run/seuil/db-ca.pem"))
      .to eq(ssl_mode: "verify_identity", sslca: "/run/seuil/db-ca.pem")
    expect(tls.call("DB_SSL_MODE" => "verify_identity")).to eq(ssl_mode: "verify_identity", sslca: "/etc/ssl/certs/ca-certificates.crt")
    # revue de code 10h43 (1) : posée mais VIDE = arrêt, jamais « absente » (une valeur vidée par erreur ne coupe pas le chiffrement).
    [ { "DB_SSL_MODE" => "" }, { "DB_SSL_MODE" => "preferred" }, { "DB_SSL_MODE" => "disabled" } ].each do |env|
      expect { tls.call(env) }.to raise_error(ArgumentError, /DB_SSL_MODE invalide/), env.inspect
    end
    [ "", "/etc/ssl/certs/ca.pem", "{ a: 1 }", "/run/seuil/db-ca.pem\n" ].each do |ca|
      expect { tls.call("DB_SSL_MODE" => "verify_identity", "DB_SSL_CA" => ca) }.to raise_error(ArgumentError, /DB_SSL_CA invalide/), ca.inspect
    end
    expect(primary_config({})[:connect_timeout]).to be_a(Integer) # le reste de la configuration est intact
  end

  it "sslca rendu en chaîne JSON (revue de code 10h43 (3)) : jamais un scalaire YAML nu" do
    expect(Rails.root.join("config/database.yml").read).to include("sslca: <%= db_ssl_ca.to_json %>")
  end
end
