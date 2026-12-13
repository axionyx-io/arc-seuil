# frozen_string_literal: true

require "rails_helper"
require "yaml"

# Exigences couvertes : V2-21, SECU-05. G5 FINAL M2 (Axionyx 11h44, revue de code 10h45 (6)) : fichier CA de la base externe monté
# au chemin FIXE /run/seuil/db-ca.pem, en lecture seule, dans CHACUN des 4 services qui parlent à la base, et (10/12,
# Axionyx 13h08) dans mysql, dont le client sert à bin/community-backup et bin/community-restore, depuis
# SEUIL_DB_CA_FILE (défaut /dev/null) ; chaque service garde ses montages d'avant (la fusion « << » d'une ancre
# remplacerait la liste : un montage sur l'ancre serait refusé ici). Lu comme « docker compose config » (pas de Docker en CI).
RSpec.describe "compose.community.yaml : fichier CA de la base externe", type: :task do
  let(:compose) { YAML.safe_load(Rails.root.join("compose.community.yaml").read, aliases: true) }
  let(:ca) { "${SEUIL_DB_CA_FILE:-/dev/null}:/run/seuil/db-ca.pem:ro" }

  it "installer, migrate, web, jobs, mysql : montages d'avant + CA en lecture seule ; config sans ; rien sur les ancres" do
    volumes = compose.fetch("services").transform_values { |service| Array(service["volumes"]) }
    expect(volumes.slice("installer", "migrate", "web", "jobs", "config")).to eq(
      "installer" => [ "seuil_config:/config", "seuil_migration:/migration", ca ],
      "migrate" => [ "seuil_config:/config", "seuil_migration:/migration", ca ],
      "web" => [ "seuil_config:/config:ro", "seuil_storage:/app/storage", ca ],
      "jobs" => [ "seuil_config:/config:ro", "seuil_storage:/app/storage", ca ],
      "config" => [ "seuil_config:/config", "seuil_migration:/migration" ]
    )
    expect(volumes["mysql"]).to eq([ "seuil_mysql:/var/lib/mysql", "seuil_config:/config:ro", "seuil_migration:/migration:ro",
                                     "./docker/mysql/my.cnf:/etc/mysql/conf.d/seuil.cnf:ro",
                                     "./docker/mysql/init.sh:/docker-entrypoint-initdb.d/10-seuil.sh:ro",
                                     "./docker/mysql/entrypoint.sh:/usr/local/bin/seuil-mysql-entrypoint.sh:ro",
                                     "./docker/mysql/env_read.sh:/usr/local/lib/seuil/env_read.sh:ro", ca ])
    expect(volumes.except("installer", "migrate", "web", "jobs", "mysql").values.flatten.grep(/db-ca/)).to eq([])
    anchors = compose.select { |key, _| key.start_with?("x-") }
    expect(anchors.values.map { |value| value.is_a?(Hash) ? value.key?("volumes") : false }).to all(be(false))
  end
end
