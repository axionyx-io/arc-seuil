# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"
require "open3"
require_relative "../../../lib/seuil/env_file"

# Exigences couvertes : V2-21, V2-22 (installation par l'assistant, docs/installation-assistant.md) ; SECU-05
# (secrets jamais lisibles par un autre compte). Le fichier /config/seuil.env est lu par Ruby (config/boot.rb) ET par
# bash (conteneur MySQL) : une valeur saisie (mot de passe SMTP) ne doit jamais rien exécuter.
RSpec.describe Seuil::EnvFile do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "seuil.env") }
  let(:tricky) { %q(a'b"c$(touch PWNED)`id`\\n$HOME;x) }

  after { FileUtils.remove_entry(dir) }


  it "relit à l'identique ce qu'il écrit, apostrophes, $, accents et barres obliques inverses compris" do
    described_class.write(path, { "SMTP_PASSWORD" => tricky, "NAME" => "Société Acme SA", "EMPTY" => "" }, header: "essai")
    expect(described_class.read(path)).to eq("SMTP_PASSWORD" => tricky, "NAME" => "Société Acme SA", "EMPTY" => "")
  end

  it "bash le lit à l'identique sans rien exécuter (set -a ; . fichier)" do
    described_class.write(path, { "SMTP_PASSWORD" => tricky })
    out, status = Open3.capture2("bash", "-c", "set -a; . \"$1\"; printf %s \"$SMTP_PASSWORD\"", "_", path, chdir: dir)
    expect(status).to be_success
    expect(out).to eq(tricky)
    expect(File.exist?(File.join(dir, "PWNED"))).to be(false)
  end

  it "écrit en 0600, atomiquement, sans fichier temporaire laissé" do
    described_class.write(path, { "A" => "1" })
    expect(File.stat(path).mode & 0o777).to eq(0o600)
    expect(Dir.children(dir)).to eq([ "seuil.env" ])
  end

  it "refuse une valeur sur plusieurs lignes ou un nom invalide, sans toucher au fichier" do
    described_class.write(path, { "A" => "1" })
    expect { described_class.write(path, { "A" => "x\nB=2" }) }.to raise_error(described_class::Invalid)
    expect { described_class.write(path, { "a-b" => "1" }) }.to raise_error(described_class::Invalid)
    expect(described_class.read(path)).to eq("A" => "1")
    expect(Dir.children(dir)).to eq([ "seuil.env" ])
  end

  it "refuse une ligne illisible sans répéter sa valeur" do
    File.write(path, "SECRET=sans-apostrophes\n")
    expect { described_class.read(path) }.to raise_error(described_class::Invalid) { |e| expect(e.message).not_to include("sans-apostrophes") }
  end

  it "charge dans ENV sans écraser ce qui est déjà fixé, et sans les clés exclues" do
    described_class.write(path, { "A" => "fichier", "B" => "fichier", "MYSQL_ROOT_PASSWORD" => "root" })
    env = { "A" => "conteneur" }
    expect(described_class.load_into(env, path, except: %w[MYSQL_ROOT_PASSWORD])).to be(true)
    expect(env).to eq("A" => "conteneur", "B" => "fichier")
    expect(described_class.load_into(env, File.join(dir, "absent"))).to be(false)
    expect(described_class.load_into(env, nil)).to be(false)
  end
end
