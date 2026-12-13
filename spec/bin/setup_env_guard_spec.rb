# frozen_string_literal: true

require "rails_helper"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

# Exigences couvertes : V2-21 (installation à blanc, Axionyx 10/12 00:39Z). .env perdu mais volume MySQL du projet
# toujours là : bin/setup générait de nouveaux secrets qui ne lisaient plus la base. Il s'arrête désormais AVANT toute
# génération, en nommant le volume. Le script tourne dans une copie (racine temporaire), jamais sur le dépôt ; « docker »
# et « df » sont des faux qui journalisent leurs appels.
RSpec.describe "bin/setup : .env absent et base déjà présente", type: :task do
  let(:root) { Pathname(Dir.mktmpdir("setup-env")) }
  let(:fakes) { root.join("fakes") }
  let(:calls) { root.join("docker-calls.log") }

  before do
    FileUtils.mkdir_p([ root.join("bin"), fakes ])
    FileUtils.cp(Rails.root.join("bin/setup"), root.join("bin/setup"))
    FileUtils.cp(Rails.root.join(".env.example"), root.join(".env.example"))
    FileUtils.cp(Rails.root.join("compose.yaml"), root.join("compose.yaml"))
    {
      "id" => "#!/bin/sh\ncase \"$1\" in -u) echo 1234 ;; -g) echo 1235 ;; *) echo 'uid=1234' ;; esac\n",
      "df" => "#!/bin/sh\necho 'Filesystem 1024-blocks Used Available Capacity Mounted'\necho 'x 1 1 99999999 1% /'\n",
      "docker" => <<~SH
        #!/bin/sh
        echo "$*" >> #{calls}
        case "$1 $2" in
          "compose version") exit 0 ;;
          "volume ls") case "$*" in *"com.docker.compose.project=${FAKE_PROJECT}"*"com.docker.compose.volume=seuil_mysql"*) [ -n "$FAKE_VOLUME" ] && echo "$FAKE_VOLUME" ;; esac; exit 0 ;;
          *) exit 1 ;;
        esac
      SH
    }.each do |name, body|
      fakes.join(name).write(body)
      fakes.join(name).chmod(0o755)
    end
  end

  after { FileUtils.rm_rf(root) }

  def setup!(volume:, project: "seuil", env: {})
    vars = { "PATH" => "#{fakes}:#{ENV.fetch('PATH')}", "SEUIL_IN_CONTAINER" => "0", "FAKE_VOLUME" => volume.to_s,
             "FAKE_PROJECT" => project, "COMPOSE_PROJECT_NAME" => nil }.merge(env)
    out, err, status = Open3.capture3(vars, root.join("bin/setup").to_s)
    [ status.exitstatus, out + err ]
  end

  def docker_calls = calls.exist? ? calls.read.lines.map(&:chomp) : []

  it ".env absent et volume MySQL du projet présent : refus avec le nom du volume, sans .env créé ni construction" do
    code, out = setup!(volume: "seuil_seuil_mysql")
    expect([ code, out ]).to match([ 1, /une base existe déjà \(volume seuil_seuil_mysql\) : restaurez votre \.env, ou supprimez le volume si les données ne comptent pas \(docker compose down -v\)/ ])
    expect(root.join(".env")).not_to exist
    expect(docker_calls.grep(/\Acompose build/)).to eq([])
  end

  it "le projet compose est COMPOSE_PROJECT_NAME s'il est fixé (worktree), sinon le name: de compose.yaml" do
    code, out = setup!(volume: "seuil-v2-x_seuil_mysql", project: "seuil-v2-x", env: { "COMPOSE_PROJECT_NAME" => "seuil-v2-x" })
    expect([ code, out ]).to match([ 1, /volume seuil-v2-x_seuil_mysql/ ])
    expect(docker_calls.grep(/\Avolume ls/).last).to include("com.docker.compose.project=seuil-v2-x")
  end

  it ".env absent et aucun volume : génération normale des secrets (puis construction des images)" do
    code, out = setup!(volume: nil)
    expect([ code, out.include?(".env créé avec des secrets aléatoires"), out.include?("une base existe déjà") ]).to eq([ 1, true, false ])
    expect(root.join(".env").read).not_to match(/=generate-me$/) # le commentaire d en-tête cite le mot
    expect(root.join(".env").read.lines.grep(/\A(SEUIL_)?[UG]ID=/)).to eq([ "SEUIL_UID=1234\n", "SEUIL_GID=1235\n" ])
    expect(docker_calls.grep(/\Acompose build web/).size).to eq(1)
    expect([ root.join(".env").stat.mode & 0o777, out.include?("resserré") ]).to eq([ 0o600, false ]) # né en 600
  end

  # Installation : .env en 644, secrets lisibles par les autres comptes. Un .env existant
  # trop ouvert est resserré en 600 avec un message, sans refus ni changement de contenu.
  it ".env existant lisible par d'autres comptes : resserré en 600, avec un message, contenu intact" do
    env = root.join(".env")
    env.write(Rails.root.join(".env.example").read.gsub("=generate-me", "=valeur-d-essai-0123456789") +
              "SEUIL_UID=1234\nSEUIL_GID=1235\n")
    env.chmod(0o644)
    before = env.read
    code, out = setup!(volume: nil)
    expect([ code, out ]).to match([ 1, include(".env était lisible par d'autres comptes (r--r--) : resserré en 600") ])
    expect([ env.stat.mode & 0o777, env.read == before ]).to eq([ 0o600, true ])
  end

  # Axionyx 10/12 00:43Z : « docker compose --profile ci run --rm ci » à la main (bash n'exporte pas UID) construisait
  # l'image en 1001 ; .env porte l'utilisateur, lu par compose.yaml. Un .env ancien le reçoit, le reste intact.
  it ".env ancien sans utilisateur des conteneurs : SEUIL_UID/SEUIL_GID ajoutés, rien d'autre ne change" do
    env = root.join(".env")
    env.write(Rails.root.join(".env.example").read.gsub("=generate-me", "=valeur-d-essai-0123456789") + "SEUIL_UID=1001\n")
    before = env.read
    expect(setup!(volume: nil).first).to eq(1)
    expect(env.read).to eq(before.sub("SEUIL_UID=1001\n", "") + "SEUIL_UID=1234\nSEUIL_GID=1235\n")
    compose = Rails.root.join("compose.yaml").read
    expect([ compose.scan("${SEUIL_UID:-${UID:-1001}}").size, compose.scan("${SEUIL_GID:-${GID:-1001}}").size,
             compose.scan(/\$\{[UG]ID:-1001\}/).size - compose.scan(/SEUIL_[UG]ID:-\$\{[UG]ID:-1001\}/).size ]).to eq([ 3, 3, 0 ])
    expect(YAML.safe_load(compose, aliases: true).dig("services", "ci", "pull_policy")).to eq("build") # jamais tirée
  end

  # Revue de code 01h14 puis 05h07 : sans « name: », docker compose prend le dossier en minuscules, sans les caractères hors
  # [a-z0-9_-], ni les tirets et soulignés de tête.
  %w[Seuil.V2 _Seuil.V2].each do |folder|
    it "sans name: dans compose.yaml, le projet est le dossier normalisé comme docker compose (#{folder} → seuilv2)" do
      dir = root.join(folder)
      FileUtils.mkdir_p(dir.join("bin"))
      FileUtils.cp(root.join(".env.example"), dir)
      FileUtils.cp(root.join("bin/setup"), dir.join("bin/setup"))
      dir.join("compose.yaml").write(root.join("compose.yaml").read.sub(/^name: seuil\n/, ""))
      vars = { "PATH" => "#{fakes}:#{ENV.fetch('PATH')}", "SEUIL_IN_CONTAINER" => "0", "FAKE_VOLUME" => "seuilv2_seuil_mysql",
               "FAKE_PROJECT" => "seuilv2", "COMPOSE_PROJECT_NAME" => nil }
      out, err, status = Open3.capture3(vars, dir.join("bin/setup").to_s)
      expect([ status.exitstatus, out + err ]).to match([ 1, /une base existe déjà \(volume seuilv2_seuil_mysql\)/ ])
    end
  end

  it ".env présent : rien n'est vérifié ni réécrit, même avec un volume" do
    env = root.join(".env")
    env.write(Rails.root.join(".env.example").read.gsub("=generate-me", "=valeur-d-essai-0123456789") +
              "SEUIL_UID=1234\nSEUIL_GID=1235\n")
    before = env.read
    code, out = setup!(volume: "seuil_seuil_mysql")
    expect([ code, out.include?("une base existe déjà"), env.read == before ]).to eq([ 1, false, true ])
    expect(docker_calls.grep(/\Avolume ls/)).to eq([])
  end
end
