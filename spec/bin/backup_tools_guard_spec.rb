# frozen_string_literal: true

require "rails_helper"
require "open3"

# Exigences couvertes : DISP-05, V2-21, V2-22 (famille de l'essai d'installation en conteneurs du 10/12, Axionyx 08h59). bin/backup et
# bin/community-backup, y compris --init-signing-key : sans les outils sur l'hôte ni l'image (docker run ne construit
# jamais), refus qui nomme les outils, l'image et la commande de construction, avant toute opération ; sans docker,
# « docker introuvable ».
RSpec.describe "bin/backup et bin/community-backup : outils de l'hôte ou image construite", type: :task do
  let(:dir) { Pathname(Dir.mktmpdir("backup-tools")) }

  after { FileUtils.rm_rf(dir) }

  def run(script, path)
    out, status = Open3.capture2e({ "PATH" => path, "SEUIL_BACKUP_SIGNING_KEY" => dir.join("sign/key").to_s },
                                  Rails.root.join("bin", script).to_s, "--init-signing-key")
    [ status.exitstatus, out ]
  end

  it "bin/community-backup : image absente → commande Community ; docker absent → « docker introuvable »" do
    expect(run("community-backup", bare_server_path(dir.join("a")))).to match([ 1, /\AREFUS : ssh-keygen age absent de l'hôte et image arc-seuil-community:local absente : construisez-la d'abord \(docker compose -f compose.community.yaml build\), puis relancez\n\z/ ])
    expect(run("community-backup", bare_server_path(dir.join("b"), docker: :absent))).to match([ 1, /docker introuvable/ ])
    expect(dir.join("sign")).not_to exist
  end

  it "bin/backup : image absente → commande de la pile compose.yaml ; docker absent → « docker introuvable »" do
    expect(run("backup", bare_server_path(dir.join("a")))).to match([ 1, /\AREFUS : ssh-keygen age ruby absent de l'hôte et image seuil-dev:local absente : construisez-la d'abord \(docker compose build web\), puis relancez\n\z/ ])
    expect(run("backup", bare_server_path(dir.join("b"), docker: :absent))).to match([ 1, /docker introuvable/ ])
    expect(dir.join("sign")).not_to exist
  end
end
