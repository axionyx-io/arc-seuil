# frozen_string_literal: true

require "rails_helper"
require "open3"
require "yaml"

# Exigences couvertes : V2-21, V2-22, DISP-05. Lot du 11/12, item 8 : base externe, plus de service MySQL local inutile.
# compose.community.yaml : le service mysql n'a aucun profil (MySQL fourni sans réglage) ; la surcouche
# compose.base-externe.yaml le retire en base externe ; bin/community-backup et bin/community-restore lisent la configuration et
# parlent à la base par le service mysql s'il tourne, sinon par un conteneur migrate éphémère. L'aller-retour réel dans
# les deux modes est joué par script/community/essai (MySQL fourni) et script/community/essai-base-externe, en Docker jetable.
RSpec.describe "Base externe : MySQL local retiré par la surcouche compose.base-externe.yaml", type: :task do
  let(:compose) { YAML.load_file(Rails.root.join("compose.community.yaml"), aliases: true) }

  # Axionyx 09h12 (revue de code 08:11, matrice Compose 2.20.3 → 2.33.1) : « compose run --pull never » est inconnu avant Compose
  # 2.32 et, sans lui, l'image est reconstruite à chaque appel (progression ou bruit « bake » sur stdout) ; COMPOSE_BAKE
  # cassait la construction sur 2.31/2.32. Les outils passent par seuil_migrate_run : docker create/start, image prête,
  # volumes EXISTANTS montés par leur nom réel lu dans compose config. Faux compose et faux docker : chaque appel consigné.
  let(:migrate_config) do
    {
      "name" => "acme",
      "services" => { "migrate" => {
        "image" => "arc-seuil-community:local", "networks" => { "default" => nil, "autre" => nil },
        "extra_hosts" => [ "db.acme.example:10.9.8.7" ],
        "environment" => { "RAILS_ENV" => "production", "SEUIL_CONFIG_FILE" => "/config/seuil.env", "SEUIL_PUBLIC_PORT" => "8080" },
        "volumes" => [
          { "type" => "volume", "source" => "seuil_config", "target" => "/config" },
          { "type" => "volume", "source" => "seuil_migration", "target" => "/migration" },
          { "type" => "bind", "source" => "/dev/null", "target" => "/run/seuil/db-ca.pem", "read_only" => true }
        ]
      } },
      "networks" => { "default" => { "name" => "acme_default" }, "autre" => { "name" => "autre_reseau" } },
      "volumes" => { "seuil_config" => { "name" => "acme_seuil_config" }, "seuil_migration" => { "name" => "acme_seuil_migration" } }
    }
  end

  # Revue du 11/12 (matrice de Compose 2.17.3 → 2.33.1) : un profil interpolé « ${…:+bundled} » retirait
  # mysql MÊME SANS réglage sur Compose 2.17 à 2.20. mysql n'a plus AUCUN profil ; la base externe passe par la
  # surcouche compose.base-externe.yaml (profil jamais activé), ajoutée par COMPOSE_FILE ou par nos scripts.
  # Dind du 11/12 (12da0555) : « compose run » d'un service à pull_policy: build écrit la progression de sa
  # reconstruction sur la SORTIE STANDARD à chaque appel (mesuré) : en base externe, config_get lisait « #1 [internal]
  # … » au lieu du nom de la base (« nom de base invalide ») ; le dump et le tar de la configuration l'auraient reçue.
  # Axionyx 08h59 : « SEUIL_EXTERNAL_DATABASE=0 » retirait le MySQL local (profil « ${…:+bundled} » : toute valeur NON
  # VIDE), et quelqu'un qui écrit 0 croyait garder sa base. Seules « 1 » et vide sont admises, partout.
  # Faux docker : « docker ps » rend un conteneur mysql du projet si MYSQL_LOCAL_TOURNE=1 (oubli de la surcouche).
  let(:fake_docker_dir) do
    Dir.mktmpdir.tap do |dir|
      File.write(File.join(dir, "docker"), <<~'SH')
        #!/bin/sh
        [ "$1" = ps ] && [ "${MYSQL_LOCAL_TOURNE:-0}" = 1 ] && case "$*" in *"com.docker.compose.project=acme"*"com.docker.compose.service=mysql"*) echo cid-mysql ;; esac
        case "$*" in *"-p seuil-lecture -f - config"*) echo '{}' ;; esac # COMPOSE_FILE lu par Compose : non posé
        exit 0
      SH
      File.chmod(0o755, File.join(dir, "docker"))
    end
  end

  # Racine d'installation propre (le dépôt a le .env de la pile de DÉVELOPPEMENT, avec son COMPOSE_FILE).
  let(:install_root) do
    Dir.mktmpdir.tap { |dir| %w[compose.community.yaml compose.base-externe.yaml].each { |f| FileUtils.cp(Rails.root.join(f), dir) } }
  end

  it "mysql : aucun profil (MySQL fourni sans réglage) ; surcouche base externe = un profil jamais activé, rien d'autre" do
    services = compose.fetch("services")
    expect(services.values.filter_map { |service| service["profiles"] }).to eq([])
    expect(YAML.load_file(Rails.root.join("compose.base-externe.yaml"))).to eq("services" => { "mysql" => { "profiles" => [ "mysql-local" ] } })
    expect(File.readlines(Rails.root.join("compose.community.yaml")).reject { |line| line.lstrip.start_with?("#") }.grep(/bundled|profiles/)).to eq([])
    expect(services.values.flat_map { |service| Array(service["depends_on"]&.keys) }.uniq).to eq([ "config" ])
  end

  # Fonction compose remplacée par un témoin qui écrit ses arguments : la commande exacte est relue.
  def tool(script, ps_services: "")
    out, err, status = Open3.capture3("bash", "-c", <<~BASH, Rails.root.join("lib/seuil/backup_common.sh").to_s, ps_services)
      set -euo pipefail
      compose() {
        case "$1" in
          ps) printf '%b' "$PS_OUT" ;;
          config) echo arc-seuil-community:local ;;
          build) echo "#1 [migrate] construit" ;;
          *) printf '[%s]' "$@"; echo ;;
        esac
      }
      docker() { [ "$1 $2" = "image inspect" ] && [ "${IMAGE_PRESENTE:-1}" = 1 ]; }
      PS_OUT=$1
      source "$0"
      #{script}
    BASH
    raise err unless status.success?

    out
  end

  it "conteneur choisi : mysql s'il tourne (exec), sinon migrate éphémère (seuil_migrate_run), env_read.sh de chaque image" do
    expect(tool('seuil_db_tool_detect; echo "$SEUIL_DB_TOOL"; seuil_db_tool tar -cf - x', ps_services: "web\\nmysql\\njobs\\n"))
      .to eq("mysql\n[exec][-T][-e][SEUIL_ENV_READ=/usr/local/lib/seuil/env_read.sh][mysql][tar][-cf][-][x]\n")
    expect(tool('seuil_db_tool_detect; echo "$SEUIL_DB_TOOL"', ps_services: "web\\njobs\\n")).to eq("migrate\n")
    expect(tool('seuil_db_tool_use autre || echo refus')).to eq("refus\n")
  end


  def migrate_run(script, image_present: true, absent_volume: "", start_rc: 0, config: migrate_config)
    Dir.mktmpdir do |dir|
      env = { "IMAGE_PRESENTE" => image_present ? "1" : "0", "VOLUME_ABSENT" => absent_volume, "START_RC" => start_rc.to_s,
              "CONFIG_JSON" => JSON.generate(config), "TRACE" => "#{dir}/calls.log" }
      out, err, status = Open3.capture3(env, "bash", "-c", <<~'BASH' + script, Rails.root.join("lib/seuil/backup_common.sh").to_s)
        set -uo pipefail
        compose() {
          echo "compose $*" >>"$TRACE"
          case "$1" in
            config) printf '%s' "$CONFIG_JSON" ;;
            build) echo "#1 [migrate] construction (progression sur stdout, Compose 2.20)"; touch "$TRACE.built" ;;
            *) echo "INATTENDU compose $*" ;;
          esac
        }
        docker() {
          echo "docker $*" >>"$TRACE"
          case "$1 $2" in
            "image inspect") [ "$IMAGE_PRESENTE" = 1 ] || [ -e "$TRACE.built" ] ;;
            "volume inspect") [ "$3" != "$VOLUME_ABSENT" ] ;;
            "network inspect") [ "$3" = acme_default ] || [ "$3" = autre_reseau ] ;;
            "network connect") : ;;
            "start -ai") cat; return "$START_RC" ;;
            "rm -f") : ;;
            *) case "$1" in create) echo cid-1 ;; *) echo "INATTENDU docker $*"; return 1 ;; esac ;;
          esac
        }
        source "$0"
      BASH
      [ out, err, status.exitstatus, File.exist?("#{dir}/calls.log") ? File.read("#{dir}/calls.log") : "" ]
    end
  end

  it "seuil_migrate_run : docker create de l'image de migrate, environnement, réseaux, hôtes, volumes EXISTANTS par leur nom réel" do
    out, err, rc, calls = migrate_run('seuil_db_tool_use migrate; printf "seuil_production\n" | seuil_db_tool cat')
    expect([ out, err, rc ]).to eq([ "seuil_production\n", "", 0 ]) # sortie du conteneur SEULE
    create = calls.lines.grep(/^docker create /).sole
    expect(create).to eq("docker create -i --add-host db.acme.example:10.9.8.7 -e RAILS_ENV=production " \
                         "-e SEUIL_CONFIG_FILE=/config/seuil.env -e SEUIL_PUBLIC_PORT=8080 -e SEUIL_ENV_READ=/app/docker/mysql/env_read.sh " \
                         "--mount type=volume,source=acme_seuil_config,target=/config " \
                         "--mount type=volume,source=acme_seuil_migration,target=/migration " \
                         "--mount type=bind,source=/dev/null,target=/run/seuil/db-ca.pem,readonly " \
                         "--network acme_default arc-seuil-community:local cat\n")
    expect(calls.lines.grep(/^docker volume inspect /)).to eq([ "docker volume inspect acme_seuil_config\n", "docker volume inspect acme_seuil_migration\n" ])
    expect(calls).to include("docker network connect autre_reseau cid-1\n").and include("docker rm -f -v cid-1\n")
    expect(calls.lines.grep(/^compose /).map(&:split).map { |words| words[1] }.uniq).to eq([ "config" ]) # jamais « compose run »
  end

  it "seuil_migrate_run : image absente construite une fois, MUETTE ; présente, jamais construite" do
    out, _, rc, calls = migrate_run('printf "seuil_production\n" | seuil_migrate_run -- cat', image_present: false)
    expect([ out, rc, calls.lines.grep(/^compose build/) ]).to eq([ "seuil_production\n", 0, [ "compose build migrate\n" ] ])
    out, _, rc, calls = migrate_run('printf "seuil_production\n" | seuil_migrate_run -- cat')
    expect([ out, rc, calls.lines.grep(/^compose build/) ]).to eq([ "seuil_production\n", 0, [] ])
  end

  it "seuil_migrate_run : volume absent refusé AVANT tout conteneur (jamais créé) ; code de sortie de la commande rendu" do
    out, err, rc, calls = migrate_run("seuil_migrate_run -- true", absent_volume: "acme_seuil_migration")
    expect([ out, rc ]).to eq([ "", 1 ])
    expect(err).to eq("volume acme_seuil_migration absent : rien n'est créé (installation ou restauration incomplète ?)\n")
    expect(calls).not_to match(/^docker (create|volume create)/)
    _, _, rc, calls = migrate_run("seuil_migrate_run -- false", start_rc: 3)
    expect([ rc, calls.lines.last ]).to eq([ 3, "docker rm -f -v cid-1\n" ])
  end

  # Axionyx 09h23 (revue de code 08:22) : « compose config » écrit chaque $ en $$ ; une surcouche network_mode ou user sur migrate
  # était ignorée. Valeurs rendues telles quelles ; host/none/bridge et user appliqués ; tout autre network_mode refusé.
  def migrate_overridden(overrides)
    config = migrate_config.deep_dup
    config["services"]["migrate"].merge!(overrides)
    config
  end

  it "seuil_migrate_run et contrôle préalable : $$ de compose config rendu $, user et network_mode host appliqués" do
    config = migrate_overridden("environment" => { "SMTP_PASSWORD" => "pa$$word" }, "user" => "1000:1000", "network_mode" => "host", "networks" => nil,
                                "extra_hosts" => [ "db.acme.example:10.9.8.7" ])
    _, _, rc, calls = migrate_run("seuil_migrate_run -- true", config: config)
    create = calls.lines.grep(/^docker create /).sole
    expect([ rc, create ]).to match([ 0, include("-e SMTP_PASSWORD=pa$word ").and(include("--user 1000:1000")).and(include("--network host")) ])
    expect(calls).not_to match(/network (inspect|connect)/)
    _, _, rc, calls = migrate_run('printf "x" | seuil_db_preflight_sql -e "SELECT 1"', config: config)
    expect([ rc, calls.lines.grep(/^docker create /).sole ]).to match([ 0, include("--user 1000:1000").and(include("--network host")) ])
  end

  it "seuil_migrate_run et contrôle préalable : network_mode d'un autre service refusé, aucun conteneur créé" do
    config = migrate_overridden("network_mode" => "service:web")
    [ "seuil_migrate_run -- true", 'printf "x" | seuil_db_preflight_sql -e "SELECT 1"' ].each do |script|
      _, err, rc, calls = migrate_run(script, config: config)
      expect([ rc, err ]).to match([ 1, include("network_mode « service:web » du service migrate non pris en charge") ]), script
      expect(calls).not_to match(/^docker create/), script
    end
  end

  it "seuil_migrate_run : un montage de l'appelant l'emporte sur la même cible ; option inconnue refusée" do
    _, _, _, calls = migrate_run('seuil_migrate_run -m "type=volume,source=acme_seuil_config,target=/config,readonly" -e A=1 -- true')
    create = calls.lines.grep(/^docker create /).sole
    expect(create.scan(/--mount \S+target=\/config\S*/)).to eq([ "--mount type=volume,source=acme_seuil_config,target=/config,readonly" ])
    expect(create).to include("-e A=1")
    _, err, rc, = migrate_run("seuil_migrate_run -v x:/y -- true")
    expect([ err, rc ]).to eq([ "seuil_migrate_run : option inconnue -v\n", 2 ])
  end

  it "Vérifier sans fichier : magasin du système de l'image qui lance le client (Debian pour migrate, Oracle Linux pour mysql)" do
    expect(tool('seuil_db_tool_use migrate; seuil_db_tls_args verify_identity "" "$SEUIL_DB_SYSTEM_CA"'))
      .to eq("--ssl-mode=VERIFY_IDENTITY\n--ssl-ca=/etc/ssl/certs/ca-certificates.crt\n")
    expect(tool('seuil_db_tool_use mysql; seuil_db_tls_args verify_identity "" "$SEUIL_DB_SYSTEM_CA"'))
      .to eq("--ssl-mode=VERIFY_IDENTITY\n--ssl-ca=/etc/pki/tls/certs/ca-bundle.crt\n")
  end



  def external_check(value, root: install_root, extra: {})
    json = JSON.generate("name" => "acme", "services" => { "config" => { "environment" => { "SEUIL_EXTERNAL_DATABASE" => value } } })
    Open3.capture3({ "PATH" => "#{fake_docker_dir}:#{ENV.fetch('PATH')}" }.merge(extra), "bash", "-c", <<~BASH, Rails.root.join("lib/seuil/backup_common.sh").to_s, json, root)
      compose() { printf '%s' "$CONFIG_JSON"; }
      CONFIG_JSON=$1 root=$2
      source "$0"
      seuil_external_database_check && echo "ADMISE${SEUIL_COMPOSE_OVERLAY:+ surcouche=$SEUIL_COMPOSE_OVERLAY}"
    BASH
  end

  it "scripts : SEUIL_EXTERNAL_DATABASE lue dans compose config ; « 1 » et vide admises, toute autre valeur refusée" do
    expect([ "1", "" ].map { |value| external_check(value).first })
      .to eq([ "ADMISE surcouche=#{install_root}/compose.base-externe.yaml\n", "ADMISE\n" ])
    %w[0 true yes 2 non].each do |value|
      out, err, status = external_check(value)
      expect([ out, status.exitstatus ]).to eq([ "", 1 ]), value
      expect(err).to start_with("SEUIL_EXTERNAL_DATABASE=#{value} refusée : « 1 » pour une base externe"), value
    end
    Dir.mktmpdir do |dir| # surcouche absente à côté de compose.community.yaml : refus
      out, err, status = external_check("1", root: dir)
      expect([ out, err, status.exitstatus ]).to eq([ "", "SEUIL_EXTERNAL_DATABASE=1 mais compose.base-externe.yaml absent à côté de compose.community.yaml : rien n'est fait.\n", 1 ])
    end
    _, err, status = Open3.capture3({ "PATH" => "#{fake_docker_dir}:#{ENV.fetch('PATH')}" }, "bash", "-c",
                                    'compose() { echo "pas du json"; }; root=$1; source "$0"; seuil_external_database_check',
                                    Rails.root.join("lib/seuil/backup_common.sh").to_s, install_root)
    expect([ err, status.exitstatus ]).to eq([ "configuration de Compose illisible (docker compose -f compose.community.yaml config)\n", 1 ])
  end

  it "base externe : un MySQL local du projet qui tourne (surcouche oubliée) est SIGNALÉ, jamais bloquant ; témoin sans lui" do
    out, err, status = external_check("1", extra: { "MYSQL_LOCAL_TOURNE" => "1" })
    expect([ out, status.exitstatus ]).to eq([ "ADMISE surcouche=#{install_root}/compose.base-externe.yaml\n", 0 ])
    expect(err).to start_with("   ATTENTION : un MySQL local du projet acme tourne pour rien (base externe")
    expect(external_check("1")[1]).to eq("")
    expect(external_check("", extra: { "MYSQL_LOCAL_TOURNE" => "1" })[1]).to eq("") # MySQL fourni : rien à signaler
  end

  def compose_function(script) = File.read(Rails.root.join(script))[/^compose\(\) \{\n.*?\n\}$/m]

  # Faux docker : écrit son dossier courant et ses arguments.
  def routed(script, env)
    Dir.mktmpdir do |bin|
      File.write(File.join(bin, "docker"), "#!/bin/sh\nprintf '%s ' \"$(pwd)\"; printf '[%s]' \"$@\"; echo\n")
      File.chmod(0o755, File.join(bin, "docker"))
      Dir.mktmpdir do |root|
        out, = Open3.capture3({ "PATH" => "#{bin}:#{ENV.fetch('PATH')}" }.merge(env), "bash", "-c", "root=#{root}; #{compose_function(script)}; cd /; compose ps")
        out.gsub(root, "ROOT")
      end
    end
  end

  it "compose() des deux scripts : -f compose.community.yaml (+ surcouche base externe), ou COMPOSE_FILE seul, depuis la racine" do
    %w[bin/community-backup bin/community-restore].each do |script|
      expect(routed(script, {})).to eq("/ [compose][-f][ROOT/compose.community.yaml][ps]\n"), script
      expect(routed(script, "SEUIL_COMPOSE_OVERLAY" => "/x/compose.base-externe.yaml"))
        .to eq("/ [compose][-f][ROOT/compose.community.yaml][-f][/x/compose.base-externe.yaml][ps]\n"), script
      expect(routed(script, "SEUIL_COMPOSE_NUE" => "1", "SEUIL_COMPOSE_OVERLAY" => "/x/ignorée")).to eq("ROOT [compose][ps]\n"), script
    end
  end

  # Axionyx 09h37 (revue de code 08:35) : une surcouche de l'exploitant listée dans COMPOSE_FILE (extra_hosts de migrate, réseau
  # d'une autre pile…) était vue par la pile et IGNORÉE par les scripts. Ils suivent désormais la même liste.
  # COMPOSE_FILE et COMPOSE_PATH_SEPARATOR sont lus PAR COMPOSE : « docker compose
  # --project-directory RACINE -f - config » sur un fichier minimal qui les interpole. Les formes réelles du .env
  # (espaces, commentaire, guillemets, export, CRLF, séparateur dans .env) sont mesurées sur les binaires de Compose
  # 2.17.3 → 2.33.1 (LOT1112_preuves/item8_suivi_mx/compose_file_lu_par_compose.txt). Ici, un faux docker rend ce que
  # Compose aurait lu (F, S) et consigne la commande et son entrée : le reste du chemin est celui des scripts.
  def detect(compose_file: "", separator: "", files: %w[compose.community.yaml compose.base-externe.yaml ops.yaml], value: "")
    Dir.mktmpdir do |root|
      files.each { |file| File.write(File.join(root, file), "services: {}\n") }
      bin = File.join(root, "bin").tap { |dir| Dir.mkdir(dir) }
      File.write(File.join(bin, "docker"), <<~'SH')
        #!/bin/sh
        case "$*" in
          "compose --project-directory "*" -p seuil-lecture -f - config --format json")
            printf '%s\n' "$*" >"$TRACE"; cat >>"$TRACE"
            printf '{"services":{"lecture":{"environment":{"F":"%s","S":"%s"}}}}' "$LU_F" "$LU_S" ;;
          ps*) exit 0 ;;
          *) echo "INATTENDU docker $*" >&2; exit 1 ;;
        esac
      SH
      File.chmod(0o755, File.join(bin, "docker"))
      json = JSON.generate("name" => "acme", "services" => { "config" => { "environment" => { "SEUIL_EXTERNAL_DATABASE" => value } } })
      env = { "PATH" => "#{bin}:#{ENV.fetch('PATH')}", "LU_F" => compose_file, "LU_S" => separator, "TRACE" => File.join(root, "trace") }
      out, err, status = Open3.capture3(env, "bash", "-c", <<~'BASH', Rails.root.join("lib/seuil/backup_common.sh").to_s, json, root)
        compose() { printf '%s' "$CONFIG_JSON"; }
        CONFIG_JSON=$1 root=$2
        source "$0"
        seuil_external_database_check && echo "nue=${SEUIL_COMPOSE_NUE:-} liste=${SEUIL_COMPOSE_LIST:-} surcouche=${SEUIL_COMPOSE_OVERLAY:+oui}"
      BASH
      trace = File.exist?(env["TRACE"]) ? File.read(env["TRACE"]).gsub(root, "ROOT") : ""
      [ out, err.gsub(root, "ROOT"), status.exitstatus, trace ]
    end
  end

  it "scripts : COMPOSE_FILE lu par Compose (projet à la racine, fichier minimal sur l'entrée standard), suivi SEUL s'il est posé" do
    out, err, rc, trace = detect
    expect([ out, err, rc ]).to eq([ "nue= liste= surcouche=\n", "", 0 ])
    expect(trace).to eq("compose --project-directory ROOT -p seuil-lecture -f - config --format json\n" \
                        "services: {lecture: {image: lecture, environment: {F: \"${COMPOSE_FILE:-}\", S: \"${COMPOSE_PATH_SEPARATOR:-}\"}}}\n")
    expect(detect(compose_file: "compose.community.yaml:ops.yaml").first).to eq("nue=1 liste=compose.community.yaml:ops.yaml surcouche=\n")
    expect(detect(compose_file: "compose.community.yaml;ops.yaml", separator: ";").first) # séparateur posé dans .env
      .to eq("nue=1 liste=compose.community.yaml;ops.yaml surcouche=\n")
    expect(detect(compose_file: "compose.community.yaml:ops$$1.yaml", files: %w[compose.community.yaml ops$1.yaml]).first)
      .to eq("nue=1 liste=compose.community.yaml:ops$1.yaml surcouche=\n") # $ échappé en $$ par compose config
  end

  it "scripts : COMPOSE_FILE qui nomme un fichier absent, ou sans compose.community.yaml : refus avant toute action" do
    expect(detect(compose_file: "compose.community.yaml:absent.yaml").first(3))
      .to eq([ "", "COMPOSE_FILE nomme ROOT/absent.yaml, absent : corrigez le fichier .env ; rien n'est fait.\n", 1 ])
    expect(detect(compose_file: "ops.yaml").first(3))
      .to eq([ "", "COMPOSE_FILE (ops.yaml) ne contient pas compose.community.yaml : corrigez le fichier .env ; rien n'est fait.\n", 1 ])
  end

  it "base externe : COMPOSE_FILE fait foi (pas de -f ajouté) ; sans compose.base-externe.yaml dans la liste : ATTENTION, jamais bloquant" do
    out, err, rc, = detect(compose_file: "compose.community.yaml:compose.base-externe.yaml:ops.yaml", value: "1")
    expect([ out, err, rc ]).to eq([ "nue=1 liste=compose.community.yaml:compose.base-externe.yaml:ops.yaml surcouche=\n", "", 0 ])
    out, err, rc, = detect(compose_file: "compose.community.yaml;compose.base-externe.yaml", separator: ";", value: "1")
    expect([ out, err, rc ]).to eq([ "nue=1 liste=compose.community.yaml;compose.base-externe.yaml surcouche=\n", "", 0 ])
    out, err, rc, = detect(compose_file: "compose.community.yaml:ops.yaml", value: "1")
    expect([ out, rc ]).to eq([ "nue=1 liste=compose.community.yaml:ops.yaml surcouche=\n", 0 ])
    expect(err).to start_with("   ATTENTION : base externe mais COMPOSE_FILE (compose.community.yaml:ops.yaml) sans compose.base-externe.yaml")
    expect(detect(value: "1").first).to eq("nue= liste= surcouche=oui\n") # sans COMPOSE_FILE : surcouche ajoutée par -f
  end

  it "restauration : archive du MySQL fourni vers une pile en base externe refusée avant toute écriture" do
    restore = File.read(Rails.root.join("bin/community-restore"))
    refusal = restore.index("la sauvegarde vient du MySQL fourni (DB_HOST=mysql) mais cette pile est réglée en base externe")
    expect(refusal).to be > restore.index("seuil_external_database_check || exit 1")
    expect(refusal).to be < restore.index('echo "== Configuration et clés')
  end

  it "scripts : la vérification passe AVANT toute action (sauvegarde : avant de joindre la base ; restauration : avant la pile)" do
    backup = File.read(Rails.root.join("bin/community-backup"))
    expect(backup.index("seuil_external_database_check || exit 1")).to be < backup.index("\nseuil_db_tool_detect\n")
    restore = File.read(Rails.root.join("bin/community-restore"))
    expect(restore.index("seuil_external_database_check || exit 1")).to be < restore.index('echo "== Configuration et clés')
    expect(restore.index("seuil_external_database_check || exit 1")).to be < restore.index("preflight_sql()")
  end

  it "pile : le service config reçoit la variable et bin/seuil-boot config refuse toute valeur hors « 1 » et vide" do
    expect(compose.dig("services", "config", "environment", "SEUIL_EXTERNAL_DATABASE")).to eq("${SEUIL_EXTERNAL_DATABASE:-}")
    Dir.mktmpdir do |dir|
      env = { "SEUIL_CONFIG_DIR" => "#{dir}/config", "SEUIL_MIGRATION_DIR" => "#{dir}/migration" }
      FileUtils.mkdir_p(env.values)
      %w[0 true].each do |value|
        out, status = Open3.capture2e(env.merge("SEUIL_EXTERNAL_DATABASE" => value), Rails.root.join("bin/seuil-boot").to_s, "config", chdir: Rails.root.to_s)
        expect([ status.exitstatus, out ]).to match([ 1, /\A\[config\] SEUIL_EXTERNAL_DATABASE=#{value} refusée : .*le MySQL local ne serait PAS démarré/ ]), value
        expect(Dir.children("#{dir}/config")).to eq([]), value # rien d'écrit
      end
      [ "1", "" ].each do |value|
        out, status = Open3.capture2e(env.merge("SEUIL_EXTERNAL_DATABASE" => value), Rails.root.join("bin/seuil-boot").to_s, "config", chdir: Rails.root.to_s)
        expect([ status.exitstatus, out ]).to match([ 0, /\[config\] (secrets générés|configuration présente)/ ]), value
      end
    end
  end

  it "les deux scripts et le relevé : compose() sans option récente ; « compose run » seulement pour écrire config et fichiers, sortie jetée" do
    files = %w[bin/community-backup bin/community-restore lib/seuil/backup_common.sh script/community/releve-restauration.sh]
    texts = files.to_h { |file| [ file, File.read(Rails.root.join(file)).lines.reject { |line| line.lstrip.start_with?("#") }.join ] }
    texts.each { |file, text| expect(text).not_to match(/--pull|--progress|COMPOSE_BAKE/), file }
    %w[bin/community-backup bin/community-restore].each do |script|
      expect(compose_function(script)).to eq(<<~'SH'.chomp), script
        compose() {
          if [ -n "${SEUIL_COMPOSE_NUE:-}" ]; then (cd "$root" && docker compose "$@")
          else docker compose -f "${root}/compose.community.yaml" ${SEUIL_COMPOSE_OVERLAY:+-f "$SEUIL_COMPOSE_OVERLAY"} "$@"; fi
        }
      SH
    end
    expect(texts.values.join.scan(/compose run [^\n]*/).map { |line| line[/ -T (\w+)/, 1] + (line.end_with?(">/dev/null") ? " jetée" : " LUE") })
      .to eq([ "config jetée", "web jetée" ])
    expect(texts["script/community/releve-restauration.sh"]).to include("compose() { dc \"$@\"; }").and include("seuil_migrate_run -e RAILS_LOG_LEVEL=warn")
    # Dind du 11/12 sur 891eac3c : en production, Rails journalise sur stdout ; au niveau info, les pièces relues
    # ajoutaient au relevé des lignes horodatées (avant ≠ après sur ces seules lignes).
    expect(texts["script/community/releve-restauration.sh"]).to include("releve_rb() { dc exec -T -e RAILS_LOG_LEVEL=warn web bin/rails runner")
  end

  # Dind du 11/12 : seuil:restore:verify tourne dans migrate, qui ne monte pas le stockage : toute pièce restaurée se
  # lisait « missing » (3 sur 3). Axionyx 08h14 : la vérification monte, en LECTURE SEULE, la source RÉELLE du
  # /app/storage de web lue dans « docker compose config » (fichiers de la pile), jamais un nom en dur. Le code Ruby du
  # script est EXÉCUTÉ ici sur trois configurations.
  def storage_source(config)
    code = File.read(Rails.root.join("bin/community-restore"))[/storage_src=\$\(compose config --format json 2>\/dev\/null \| tool ruby -rjson -e '(.*?)'\)/m, 1]
    out, status = Open3.capture2("ruby", "-rjson", "-e", code, stdin_data: JSON.generate(config))
    status.success? ? out : :refus
  end

  it "vérification : source du stockage de web lue dans compose config (volume résolu, dossier de surcouche, absent)" do
    web = ->(mount) { { "services" => { "web" => { "volumes" => [ { "type" => "volume", "source" => "seuil_config", "target" => "/config" }, mount ] } } } }
    expect(storage_source(web.({ "type" => "volume", "source" => "seuil_storage", "target" => "/app/storage" })
      .merge("volumes" => { "seuil_storage" => { "name" => "acme_seuil_storage" } }))).to eq("volume acme_seuil_storage")
    expect(storage_source(web.({ "type" => "bind", "source" => "/srv/stockage-acme", "target" => "/app/storage" }))).to eq("bind /srv/stockage-acme")
    expect(storage_source(web.({ "type" => "volume", "source" => "autre", "target" => "/data" }))).to eq(:refus)
  end

  it "vérification : monte cette source en lecture seule, après contrôle de son existence et après la pose des fichiers" do
    restore = File.read(Rails.root.join("bin/community-restore"))
    verify = restore[/^run_rails_with_storage\(\) \{\n.*?\n\}\nrun_rails_with_storage seuil:restore:verify$/m]
    expect(verify).to include('-m "type=${storage_src%% *},source=${storage_src#* },target=/app/storage,readonly"')
      .and include("-e SEUIL_DATABASE_ROLE=admin")
    expect(restore.index('docker volume inspect "${storage_src#volume }"')).to be < restore.index(verify)
    expect(restore.index("== Fichiers (volume seuil_storage)")).to be < restore.index("storage_src=$(")
    expect(restore).not_to include("_seuil_storage:/app/storage")
  end

  it "les deux scripts ne joignent plus le conteneur mysql en dur, et env_read.sh entre dans l'image" do
    %w[bin/community-backup bin/community-restore].each do |script|
      expect(File.read(Rails.root.join(script))).not_to include("exec -T mysql")
    end
    expect(File.readlines(Rails.root.join(".dockerignore"), chomp: true).grep(/\Adocker/)).to eq([])
  end
end
