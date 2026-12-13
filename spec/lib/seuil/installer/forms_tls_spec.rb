# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require_relative "../../../../lib/seuil/installer/forms"

# Exigences couvertes : V2-21 (assistant, base externe), SECU-05. G5 FINAL M2 (Axionyx 10/12 11h26-11h46, revue de code 10h43-10h46) :
# chiffrement de la connexion à une base EXTERNE, choisi à l'écran 2, écrit dans seuil.env (DB_SSL_*). Fichier CA : chemin
# FIXE /run/seuil/db-ca.pem (SEUIL_DB_CA_FILE), lu SEULEMENT pour « Vérifier ». forms.rb est chargé SEUL ici (sans app.rb).
RSpec.describe Seuil::Installer::Forms do
  let(:params) do
    { "mode" => "external", "name" => "seuil_ext", "host" => "db.exemple.ch", "port" => "3306", "app_user" => "app",
      "app_password" => "a" * 40, "admin_user" => "adm", "admin_password" => "b" * 40 }
  end
  let(:other) { { address: { "host" => "a.exemple.ch", "url" => "https://a.exemple.ch", "https" => true }, mail: { "skip" => "1" } } }
  let(:dir) { Dir.mktmpdir }

  after { FileUtils.chmod_R(0o700, dir) && FileUtils.remove_entry(dir) }

  def ssl_keys(database) = described_class.settings(database: database, **other).select { |key, _| key.start_with?("DB_SSL") }

  # États du chemin fixe : périphérique (/dev/null, défaut du montage), absent, fichier vide → système ; fichier ordinaire
  # non vide lisible → fichier fourni ; répertoire (chemin hôte faux : Docker en crée un), illisible, lien cassé → erreur.
  def ca_state(state)
    path = File.join(dir, "db-ca.pem")
    case state
    when :dev_null then return "/dev/null"
    when :absent then nil
    when :empty then File.write(path, "")
    when :valid then File.write(path, "-----BEGIN CERTIFICATE-----\n")
    when :directory then Dir.mkdir(path)
    when :unreadable then File.write(path, "x") && File.chmod(0o000, path)
    when :broken_link then File.symlink(File.join(dir, "disparu.pem"), path)
    end
    path
  end

  it "3 choix × 7 états du fichier : l'erreur n'existe QUE pour « Vérifier » ; DB_SSL_CA seulement pour un fichier fourni" do
    skip "root lit un fichier 0000 : lancer en utilisateur app" if Process.uid.zero?
    states = %i[dev_null absent empty valid directory unreadable broken_link]
    seen = states.to_h do |state|
      allow(described_class).to receive(:ca_file).and_return(ca_state(state))
      results = %w[required verify disabled].map do |tls|
        values, errors = described_class.database(params.merge("tls" => tls), {})
        [ errors["tls"], ssl_keys(values) ]
      end
      FileUtils.rm_rf(File.join(dir, "db-ca.pem"))
      [ state, results ]
    end
    system = [ [ nil, { "DB_SSL_MODE" => "required" } ], [ nil, { "DB_SSL_MODE" => "verify_identity" } ], [ nil, {} ] ]
    error = [ [ nil, { "DB_SSL_MODE" => "required" } ], [ "ca_unreadable", anything ], [ nil, {} ] ]
    expect(seen).to match(
      dev_null: system, absent: system, empty: system,
      valid: [ [ nil, { "DB_SSL_MODE" => "required" } ],
               [ nil, { "DB_SSL_MODE" => "verify_identity", "DB_SSL_CA" => "/run/seuil/db-ca.pem" } ], [ nil, {} ] ],
      directory: error, unreadable: error, broken_link: error
    )
  end

  it "défaut « exiger » ; valeur forgée → « exiger » ; MySQL fourni : rien d'écrit ; aucun chemin saisi n'est lu" do
    default, = described_class.database(params, {})
    forged, = described_class.database(params.merge("tls" => "prefer"), {})
    smuggled, = described_class.database(params.merge("tls" => "verify", "ssl_ca" => "/etc/shadow"), {})
    bundled, = described_class.database({ "mode" => "bundled", "name" => "seuil_production", "tls" => "verify" },
                                        "DB_HOST" => "mysql", "DB_PORT" => "3306")
    expect([ default["tls"], forged["tls"], smuggled["ssl_ca"], ssl_keys(bundled) ]).to eq([ "required", "required", "", {} ])
    expect(described_class.ca_file).to eq("/run/seuil/db-ca.pem")
  end
end
