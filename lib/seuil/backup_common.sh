# shellcheck shell=bash
# Fonctions communes à bin/backup et bin/restore (DISP-05, ADR-0026), chargées par `source` après `cd` à la racine.
# Attend : root (racine de l'installation), compose() (docker compose du projet visé).

seuil_realpath() { readlink -f "$1" 2>/dev/null || realpath "$1" 2>/dev/null || echo "$1"; }

# Dossier de travail 0700 HORS du dépôt : le dépôt est monté en écriture dans les conteneurs en développement ; un
# fichier en clair ou en attente de signature n'y passe jamais. TMPDIR situé dans le
# dépôt refusé ; espace libre contrôlé (au moins $2 Kio).
seuil_tmpdir() {
  local base dir avail repo
  base=$(seuil_realpath "${TMPDIR:-/tmp}")
  repo=$(cd "$root" && pwd -P)
  case "${base}/" in "${repo}/"*) echo "REFUS : TMPDIR (${base}) est dans le dépôt" >&2; return 1 ;; esac
  avail=$(df -Pk "$base" | awk 'NR==2{print $4}')
  [ "$avail" -ge "$2" ] || { echo "REFUS : espace insuffisant dans ${base} (${avail} Kio libres, ${2} Kio nécessaires)" >&2; return 1; }
  dir=$(mktemp -d "${base}/seuil-$1.XXXXXX")
  chmod 700 "$dir"
  echo "$dir"
}

# Restes d'un passage tué brutalement (plus d'un jour), à soi seulement.
seuil_purge_stale() {
  find "$(seuil_realpath "${TMPDIR:-/tmp}")" -maxdepth 1 -name "seuil-$1.*" -user "$(id -u)" -mmin +1440 -exec rm -rf {} + 2>/dev/null || true
}

# Une sauvegarde ou une restauration à la fois par installation : flock sur un fichier du dossier PRIVÉ (0700) de
# l'utilisateur, jamais dans un /tmp partagé où un autre compte pourrait le squatter. Le verrou
# tombe avec le processus (pas de pid réutilisé, pas de verrou périmé). La sauvegarde de sécurité lancée par
# bin/restore hérite du verrou (SEUIL_BACKUP_LOCK_HELD). Sans flock (macOS), dossier atomique dans ce même dossier privé.
seuil_lock() {
  [ -n "${SEUIL_BACKUP_LOCK_HELD:-}" ] && return 0
  local dir id
  dir="${XDG_RUNTIME_DIR:-$HOME/.cache}/seuil"
  mkdir -p "$dir" && chmod 700 "$dir"
  id=$(printf '%s' "$root" | cksum | cut -d' ' -f1)
  SEUIL_LOCK_FILE="${dir}/backup-${id}.lock"
  if command -v flock >/dev/null; then
    exec 9>"$SEUIL_LOCK_FILE"
    flock -n 9 || { echo "REFUS : une sauvegarde ou une restauration de cette installation est déjà en cours" >&2; exit 1; }
  else
    mkdir "${SEUIL_LOCK_FILE}.d" 2>/dev/null ||
      { echo "REFUS : une sauvegarde ou une restauration est déjà en cours (${SEUIL_LOCK_FILE}.d)" >&2; exit 1; }
    SEUIL_LOCK_DIR="${SEUIL_LOCK_FILE}.d"
  fi
  export SEUIL_BACKUP_LOCK_HELD=1
}

seuil_unlock() {
  if [ -n "${SEUIL_LOCK_DIR:-}" ]; then rm -rf "$SEUIL_LOCK_DIR"; fi
}

# La clé de signature ne doit pas être atteignable depuis le dépôt : ni dedans, ni lien symbolique ou lien en dur
# vers un fichier du dépôt.
seuil_check_signing_key() {
  local key="$1" repo real links
  repo=$(cd "$root" && pwd -P)
  real=$(seuil_realpath "$key")
  case "${real}/" in
    "${repo}/"*) echo "REFUS : clé de signature dans le dépôt (${key} → ${real}) : placez-la hors du dépôt" >&2; exit 1 ;;
  esac
  if [ -e "$key" ]; then
    links=$(stat -c %h "$key" 2>/dev/null || stat -f %l "$key")
    [ "$links" = 1 ] || { echo "REFUS : clé de signature avec ${links} liens en dur (${key})" >&2; exit 1; }
  fi
}

# Outil de l'hôte, sinon celui de l'image par `docker run` : chemin absolu (le PATH de l'image commence par /app/bin),
# réseau coupé, ni .env ni montage du dépôt, seulement les montages de $SEUIL_TOOL_MOUNTS (dossier de travail, clés).
# Image : SEUIL_TOOL_IMAGE (défaut seuil-dev:local, celle du compose).
seuil_tool() {
  local name="$1" path mounts=()
  shift
  if command -v "$name" >/dev/null; then "$name" "$@"; return; fi
  case "$name" in
    age | age-keygen | ssh-keygen) path="/usr/bin/${name}" ;;
    ruby) path="/usr/local/bin/ruby" ;;
    *) echo "outil inconnu : ${name}" >&2; return 1 ;;
  esac
  read -r -a mounts <<<"${SEUIL_TOOL_MOUNTS:-}"
  docker run --rm -i --network none -u "$(id -u):$(id -g)" -e HOME=/tmp "${mounts[@]}" --entrypoint "$path" \
    "${SEUIL_TOOL_IMAGE:-seuil-dev:local}" "$@"
}

# Outils exigés par seuil_tool / seuil_ruby : ceux de l'hôte, sinon l'image (« docker run » ne la construit JAMAIS).
# Ni l'un ni l'autre : refus qui nomme les outils, l'image et la commande de construction, AVANT tout usage ; sans lui,
# l'échec se lisait « signature invalide : archive modifiée », « déchiffrement impossible (clé age ?) » ou « des services
# peuvent écrire le code », faux sur la cause (essai d'installation en conteneurs du 10/12, serveur neuf).
# Arguments : commande de construction de l'image PAR DÉFAUT, cette image, puis les outils. SEUIL_TOOL_IMAGE surchargé
# (autre image) : la commande ne la produirait pas, le refus dit « construisez ou récupérez cette image ».
seuil_require_tools() {
  local build="$1" default_image="$2" image="${SEUIL_TOOL_IMAGE:-$2}" missing=() name remedy
  shift 2
  for name in "$@"; do command -v "$name" >/dev/null || missing+=("$name"); done
  [ "${#missing[@]}" = 0 ] && return 0
  command -v docker >/dev/null || {
    echo "REFUS : ${missing[*]} absent de l'hôte et docker introuvable : installez Docker (ou ces outils), puis relancez" >&2
    exit 1
  }
  docker image inspect "$image" >/dev/null 2>&1 && return 0
  if [ "$image" = "$default_image" ]; then remedy="construisez-la d'abord (${build})"
  else remedy="construisez ou récupérez cette image (SEUIL_TOOL_IMAGE)"; fi
  echo "REFUS : ${missing[*]} absent de l'hôte et image ${image} absente : ${remedy}, puis relancez" >&2
  exit 1
}

# Script Ruby de lib/seuil (sans Rails) : ruby de l'hôte, sinon celui de l'image avec lib/seuil monté en lecture seule.
seuil_ruby() {
  local script="$1"
  shift
  if command -v ruby >/dev/null; then ruby "lib/seuil/${script}" "$@"; return; fi
  SEUIL_TOOL_MOUNTS="${SEUIL_TOOL_MOUNTS:-} -v ${root}/lib/seuil:/opt/seuil-lib:ro" seuil_tool ruby "/opt/seuil-lib/${script}" "$@"
}

# Aucun service ne doit pouvoir écrire le code exécuté avec la clé (scripts, lib/, .git, .env) : tous les profils
# examinés, tout montage du dépôt en écriture hors tmp/, log/, storage/ (lib/seuil/code_mount_check.rb). En production :
# REFUS, y compris si la configuration ne se lit pas. En développement : avertissement. Exemption : le projet isolé de
# bin/restore-check (réseau interne, installation jetable), désigné par SEUIL_CODE_MOUNT_CHECK=restore-check ET un
# projet compose seuil-restore-*.
seuil_check_code_mount() {
  local rails_env="$1" config report
  if [ "${SEUIL_CODE_MOUNT_CHECK:-}" = "restore-check" ]; then
    case " ${SEUIL_COMPOSE_FLAGS:-} " in *" -p seuil-restore-"*) return 0 ;; esac
  fi
  if ! config=$(compose --profile '*' config --format json 2>/dev/null); then
    [ "$rails_env" = "production" ] && { echo "REFUS : configuration compose illisible : montages du code non vérifiables" >&2; exit 1; }
    echo "   ATTENTION : configuration compose illisible, montages du code non vérifiés" >&2
    return 0
  fi
  report=$(printf '%s' "$config" | seuil_ruby code_mount_check.rb "$(cd "$root" && pwd -P)") && return 0
  if [ "$rails_env" = "production" ]; then
    echo "REFUS : des services peuvent écrire le code d'Arc Seuil (docs/exploitation.md, compose.production.yaml) :" >&2
    printf '%s\n' "$report" | sed 's/^/   /' >&2
    exit 1
  fi
  echo "   ATTENTION : des services peuvent écrire ce dépôt (développement) ; interdit en production :" >&2
  printf '%s\n' "$report" | sed 's/^/     /' >&2
}

# storage.tar : seulement storage/, ni lien, ni fichier spécial, ni « .. » ; vérifié à la sauvegarde comme à la
# restauration (une archive signée doit rester restaurable).
seuil_check_storage_tar() {
  local entry
  while IFS= read -r entry; do
    case "$entry" in
      storage | storage/ | storage/*) ;;
      *) echo "storage.tar : entrée hors de storage/ (${entry})"; return 1 ;;
    esac
    case "/${entry}/" in */../* | */./*) echo "storage.tar : chemin relatif interdit (${entry})"; return 1 ;; esac
  done < <(tar -tf "$1")
  [ -z "$(tar -tvf "$1" | cut -c1 | grep -v -- '[-d]')" ] || { echo "storage.tar : lien ou fichier spécial"; return 1; }
}

# Base EXTERNE (essai d'installation en conteneurs du 10/12, Axionyx 13h08) : options TLS du client mysql / mysqldump du conteneur mysql
# (client Oracle, Oracle Linux 9) vers DB_HOST, d'après DB_SSL_MODE et DB_SSL_CA LUS COMME DONNÉES (env_read.sh), jamais
# sourcés ni interprétés : seules les valeurs écrites par bin/seuil-config sont admises ; toute autre est REFUSÉE avant
# la moindre connexion. DB_SSL_CA n'est lu que par verify_identity. Une option par ligne ; rien (connexion d'avant) pour
# la base interne sans DB_SSL_MODE.
# Vérifier sans fichier fourni : magasin du système de l'image mysql (mesuré le 10/12 : /etc/pki/tls/certs/ca-bundle.crt).
# Lecteur des fichiers de configuration (le même que dans le conteneur mysql).
# shellcheck source=docker/mysql/env_read.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../docker/mysql/env_read.sh"
# Longueur d'une valeur en CARACTÈRES (revue de code 13h09 : en locale C, « é » compte 2) : locale UTF-8 imposée au sous-shell,
# vérifiée ; échec (rc 1) si aucune n'est disponible. Imprime la longueur.
seuil_char_length() {
  local value=$1 loc probe
  for loc in C.UTF-8 C.utf8 en_US.UTF-8; do
    probe=$(LC_ALL=$loc bash -c 'x=é; printf %s "${#x}"' 2>&1) || continue
    [ "$probe" = 1 ] && { LC_ALL=$loc bash -c 'printf %s "${#1}"' _ "$value"; return 0; }
  done
  echo "aucune locale UTF-8 sur cet hôte (C.UTF-8) : longueur en caractères impossible" >&2; return 1
}

SEUIL_DB_CA_FILE_IN_CONTAINER=/run/seuil/db-ca.pem
SEUIL_DB_SYSTEM_CA_MYSQL_IMAGE=/etc/pki/tls/certs/ca-bundle.crt # image mysql (Oracle Linux)
SEUIL_DB_SYSTEM_CA_APP_IMAGE=/etc/ssl/certs/ca-certificates.crt  # image de l'application (Debian, ca-certificates)
seuil_db_tls_args() {
  local mode=$1 ca=$2 system_ca=${3:-$SEUIL_DB_SYSTEM_CA_MYSQL_IMAGE}
  # Même règle partout : le CA n'est lu que par verify_identity ; ailleurs il est ignoré, mais une valeur
  # autre que vide ou le chemin fixe reste une donnée invalide, refusée.
  case "$ca" in "" | "$SEUIL_DB_CA_FILE_IN_CONTAINER") ;; *)
    echo "DB_SSL_CA inattendu dans seuil.env (seulement ${SEUIL_DB_CA_FILE_IN_CONTAINER}) : refusé" >&2; return 1 ;; esac
  case "$mode" in
    "") ;;
    required) printf '%s\n' --ssl-mode=REQUIRED ;;
    verify_identity) printf '%s\n' --ssl-mode=VERIFY_IDENTITY "--ssl-ca=${ca:-$system_ca}" ;;
    *) echo "DB_SSL_MODE inattendu dans seuil.env (required ou verify_identity) : refusé" >&2; return 1 ;;
  esac
}

# Conteneur qui lit la configuration (/config, /migration) et parle à MySQL pour bin/community-backup et
# bin/community-restore (lot du 11/12, item 8) : le service mysql quand il tourne (MySQL fourni, ou base externe
# installée avant SEUIL_EXTERNAL_DATABASE) ; sinon un conteneur migrate ÉPHÉMÈRE (image de l'application : client MySQL
# d'Oracle, mêmes montages que l'application, CA de la base externe compris), jamais web ni jobs (qui ne montent pas
# /migration). Choix : seuil_db_tool_use mysql|migrate, ou seuil_db_tool_detect (fonction compose de l'appelant).
seuil_db_tool_use() {
  case "$1" in
    mysql) SEUIL_DB_TOOL=mysql SEUIL_DB_ENV_READ=/usr/local/lib/seuil/env_read.sh SEUIL_DB_SYSTEM_CA=$SEUIL_DB_SYSTEM_CA_MYSQL_IMAGE ;;
    migrate) SEUIL_DB_TOOL=migrate SEUIL_DB_ENV_READ=/app/docker/mysql/env_read.sh SEUIL_DB_SYSTEM_CA=$SEUIL_DB_SYSTEM_CA_APP_IMAGE ;;
    *) echo "outil de base inconnu : $1" >&2; return 1 ;;
  esac
}
seuil_db_tool_detect() {
  if compose ps --status running --services 2>/dev/null | grep -qx mysql; then seuil_db_tool_use mysql; else seuil_db_tool_use migrate; fi
}
# seuil_compose_files_detect : la liste de fichiers Compose de la PILE (Axionyx 09h37, revue de code 08:35). Lue PAR COMPOSE
# lui-même (Axionyx 09h45, revue de code 08:44 : ma lecture du .env refusait espaces et commentaire en fin de ligne et le
# séparateur posé dans .env, que Compose accepte) : un fichier minimal sur l'entrée standard, projet à la racine,
# interpole ${COMPOSE_FILE} et ${COMPOSE_PATH_SEPARATOR} avec les règles de Compose (environnement d'abord, puis .env :
# guillemets, export, CRLF, commentaire, espaces ; mesuré sur Compose 2.17.3 → 2.33.1). Posée : compose() des scripts
# la suit SEULE (commande nue depuis la racine) : surcouches de l'exploitant comprises (extra_hosts, réseau d'une autre
# pile…). Sinon : -f compose.community.yaml (+ base externe). Chaque fichier listé doit exister et compose.community.yaml
# doit y figurer : refus sinon, avant toute action.
seuil_compose_files_detect() {
  local got list="" sep="" file found=0
  SEUIL_COMPOSE_NUE=""
  got=$(printf '%s\n' 'services: {lecture: {image: lecture, environment: {F: "${COMPOSE_FILE:-}", S: "${COMPOSE_PATH_SEPARATOR:-}"}}}' |
    docker compose --project-directory "$root" -p seuil-lecture -f - config --format json 2>/dev/null |
    seuil_tool ruby -rjson -e '
      begin
        e = JSON.parse($stdin.read).dig("services", "lecture", "environment") || {}
      rescue JSON::ParserError
        exit 1
      end
      # « compose config » écrit chaque $ en $$ (revue de code 08:22) ; une ligne par valeur.
      puts e["S"].to_s.gsub("$$", "$"), e["F"].to_s.gsub("$$", "$")') ||
    { echo "fichier .env de ${root} illisible par Compose (docker compose config) : corrigez-le ; rien n'est fait." >&2; return 1; }
  { IFS= read -r sep; IFS= read -r list; } <<<"$got"
  [ -n "$list" ] || return 0
  sep=${sep:-:}
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    case "$file" in /*) ;; *) file="${root}/${file}" ;; esac
    [ -f "$file" ] || { echo "COMPOSE_FILE nomme ${file}, absent : corrigez le fichier .env ; rien n'est fait." >&2; return 1; }
    [ "$(seuil_realpath "$file")" = "$(seuil_realpath "${root}/compose.community.yaml")" ] && found=1
  done <<<"$(printf '%s\n' "$list" | tr "$sep" '\n')"
  [ "$found" = 1 ] || { echo "COMPOSE_FILE (${list}) ne contient pas compose.community.yaml : corrigez le fichier .env ; rien n'est fait." >&2; return 1; }
  SEUIL_COMPOSE_NUE=1
  SEUIL_COMPOSE_LIST=$list
  SEUIL_COMPOSE_SEP=$sep
}
# seuil_external_database_check : SEUIL_EXTERNAL_DATABASE telle que Compose la voit (.env ou environnement, lue dans
# « docker compose config » au service config) ; seules « 1 » et vide sont admises (Axionyx 08h59 : « 0 » retirait le
# MySQL local sans le dire). Refus avant toute action, rend 1. « 1 » : SEUIL_COMPOSE_OVERLAY désigne la surcouche
# compose.base-externe.yaml, que compose() des scripts ajoute (même liste de services que la pile ; Axionyx 09h27) ; un
# conteneur mysql du projet qui tourne quand même (commande lancée avec « -f compose.community.yaml » seul) est SIGNALÉ,
# jamais bloquant.
seuil_external_database_check() {
  local value project running
  seuil_compose_files_detect || return 1
  value=$(compose config --format json 2>/dev/null | seuil_tool ruby -rjson -e '
    begin
      c = JSON.parse($stdin.read)
    rescue JSON::ParserError
      exit 1
    end
    print c.dig("services", "config", "environment", "SEUIL_EXTERNAL_DATABASE").to_s') ||
    { echo "configuration de Compose illisible (docker compose -f compose.community.yaml config)" >&2; return 1; }
  case "$value" in
    "") SEUIL_COMPOSE_OVERLAY=""; return 0 ;;
    1)
      [ -f "${root}/compose.base-externe.yaml" ] ||
        { echo "SEUIL_EXTERNAL_DATABASE=1 mais compose.base-externe.yaml absent à côté de compose.community.yaml : rien n'est fait." >&2; return 1; }
      if [ -n "${SEUIL_COMPOSE_NUE:-}" ]; then
        # La liste de la pile fait foi : sans la surcouche, la pile démarre un MySQL local inutile ; dit, jamais bloquant.
        SEUIL_COMPOSE_OVERLAY=""
        case "${SEUIL_COMPOSE_SEP}${SEUIL_COMPOSE_LIST}${SEUIL_COMPOSE_SEP}" in
          *compose.base-externe.yaml"${SEUIL_COMPOSE_SEP}"*) ;;
          *) echo "   ATTENTION : base externe mais COMPOSE_FILE (${SEUIL_COMPOSE_LIST}) sans compose.base-externe.yaml : la pile démarre un MySQL local inutile (sans risque) ; ajoutez-la au fichier .env." >&2 ;;
        esac
      else
        SEUIL_COMPOSE_OVERLAY="${root}/compose.base-externe.yaml"
      fi
      project=$(compose config --format json 2>/dev/null | seuil_tool ruby -rjson -e 'print JSON.parse($stdin.read)["name"].to_s' 2>/dev/null) || project=""
      if [ -n "$project" ]; then
        running=$(docker ps -q --filter "label=com.docker.compose.project=${project}" --filter "label=com.docker.compose.service=mysql" </dev/null 2>/dev/null || true)
        [ -z "$running" ] || echo "   ATTENTION : un MySQL local du projet ${project} tourne pour rien (base externe ; commande lancée avec « -f compose.community.yaml » seul ?) : docker compose rm -sf mysql l'arrête, sans risque pour les données." >&2
      fi
      return 0 ;;
  esac
  echo "SEUIL_EXTERNAL_DATABASE=${value} refusée : « 1 » pour une base externe (aucun MySQL local), vide ou absente pour le MySQL fourni ; corrigez le fichier .env à côté de compose.community.yaml. Rien n'est fait." >&2
  return 1
}
# seuil_image_ready IMAGE SERVICE : l'image existe, sinon « compose build SERVICE » une fois, muet (sa progression, sur
# la sortie standard dans certaines versions de Compose, ne se mêle jamais à une sortie lue).
seuil_image_ready() {
  docker image inspect "$1" </dev/null >/dev/null 2>&1 && return 0
  compose build "$2" </dev/null >/dev/null 2>&1 && docker image inspect "$1" </dev/null >/dev/null 2>&1 ||
    { echo "image $1 absente et non construite (docker compose -f compose.community.yaml build $2)" >&2; return 1; }
}

# seuil_migrate_run [-e CLÉ=VALEUR]… [-m SPEC_DE_MONTAGE]… -- COMMANDE… : la commande dans un conteneur JETABLE de
# l'image du service migrate, tel que « docker compose config » le résout (fichiers de la pile, seuil_compose_files_detect) : son environnement, ses
# réseaux (ceux qui existent ; le premier à la création, les autres par « network connect »), extra_hosts, dns, et ses
# volumes : un volume nommé est monté par son NOM RÉEL et seulement s'il EXISTE (jamais créé : refus sinon), un fichier
# ou dossier lié par --mount bind (jamais créé). -m ajoute un montage (--mount, même contrôle d'existence pour un
# volume). Entrée et sorties standard sont celles du conteneur, rien d'autre ; code de sortie = celui de la commande.
# Le conteneur est retiré (rm -f -v) dans tous les cas, Ctrl-C compris.
# Axionyx 09h12 (revue de code 08:11, matrice Compose 2.20.3 → 2.33.1) : jamais « compose run » pour un outil : « --pull » est
# inconnu avant Compose 2.32, et sans lui l'image est reconstruite à chaque appel, progression ou bruit « bake » sur la
# sortie standard ; COMPOSE_BAKE=true cassait la construction sur 2.31 et 2.32.
seuil_migrate_run() {
  local conf line image="" networks=() options=() mounts=() caller_env=() name rc=0 saved_traps out_rc spec vol
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
    case "$1" in
      -e) caller_env+=(-e "$2"); shift 2 ;;
      -m) mounts+=("$2"); shift 2 ;;
      *) echo "seuil_migrate_run : option inconnue $1" >&2; return 2 ;;
    esac
  done
  [ "${1:-}" = "--" ] && shift
  conf=$(compose config --format json 2>/dev/null | seuil_tool ruby -rjson -e '
    begin
      c = JSON.parse($stdin.read)
    rescue JSON::ParserError
      abort("configuration de Compose illisible")
    end
    m = c.dig("services", "migrate") or abort("service migrate absent")
    # « compose config » échappe chaque $ en $$ (sortie réinterpolable ; revue de code 08:22, mesuré) : valeur rendue telle quelle.
    plain = ->(v) { v.to_s.gsub("$$", "$") }
    puts "image #{m.fetch("image")}"
    case (mode = m["network_mode"])
    when nil then nil
    when "host", "none", "bridge" then puts "netmode #{mode}"
    else abort("network_mode « #{mode} » du service migrate non pris en charge par les scripts : retirez-le de la surcouche")
    end
    puts "user #{plain.(m["user"])}" if m["user"]
    nets = m["networks"].is_a?(Hash) ? m["networks"].keys : Array(m["networks"])
    nets = [ "default" ] if nets.empty? && mode.nil?
    nets.each { |k| puts "network #{c.dig("networks", k, "name") || k}" }
    hosts = m["extra_hosts"]
    (hosts.is_a?(Hash) ? hosts.map { |h, ip| "#{h}:#{Array(ip).first}" } : Array(hosts)).each { |h| puts "host #{plain.(h).sub("=", ":")}" }
    Array(m["dns"]).each { |d| puts "dns #{plain.(d)}" }
    env = m["environment"].is_a?(Hash) ? m["environment"] : Array(m["environment"]).to_h { |e| e.split("=", 2) }
    env.each { |k, v| v.nil? || v.to_s.include?("\n") ? (abort("variable #{k} multiligne") if v) : puts("env #{k}=#{plain.(v)}") }
    Array(m["volumes"]).each do |v|
      ro = v["read_only"] ? ",readonly" : ""
      case v["type"]
      when "volume" then puts "mount type=volume,source=#{c.dig("volumes", v["source"], "name") || v["source"]},target=#{v["target"]}#{ro}"
      when "bind" then puts "mount type=bind,source=#{plain.(v["source"])},target=#{v["target"]}#{ro}"
      else abort("montage #{v["type"]} du service migrate non pris en charge")
      end
    end') || { echo "compose.community.yaml : service migrate illisible" >&2; return 1; }
  while IFS= read -r line; do
    case "$line" in
      "image "*) image=${line#image } ;;
      "network "*) docker network inspect "${line#network }" </dev/null >/dev/null 2>&1 && networks+=("${line#network }") ;;
      "host "*) options+=(--add-host "${line#host }") ;;
      "dns "*) options+=(--dns "${line#dns }") ;;
      "env "*) options+=(-e "${line#env }") ;;
      "netmode "*) options+=(--network "${line#netmode }") ;;
      "user "*) options+=(--user "${line#user }") ;;
      "mount "*) mounts+=("${line#mount }") ;;
    esac
  done <<<"$conf"
  [ -n "$image" ] || { echo "image du service migrate introuvable" >&2; return 1; }
  # -e de l'appelant APRÈS l'environnement du service : la dernière valeur l'emporte (ex. RAILS_LOG_LEVEL).
  options+=(${caller_env[@]+"${caller_env[@]}"})
  # Un -m de l'appelant (lu avant ceux du service) l'emporte sur la même cible (ex. stockage en lecture seule).
  for spec in ${mounts[@]+"${mounts[@]}"}; do
    case "$spec" in
      type=volume,*)
        vol=${spec#type=volume,source=}; vol=${vol%%,*}
        docker volume inspect "$vol" </dev/null >/dev/null 2>&1 ||
          { echo "volume ${vol} absent : rien n'est créé (installation ou restauration incomplète ?)" >&2; return 1; } ;;
    esac
  done
  local seen="" target
  for spec in ${mounts[@]+"${mounts[@]}"}; do
    target=${spec#*,target=}; target=${target%%,*}
    case " $seen " in *" $target "*) continue ;; esac
    seen="$seen $target"
    options+=(--mount "$spec")
  done
  seuil_image_ready "$image" migrate || return 1
  [ "${#networks[@]}" -gt 0 ] && options+=(--network "${networks[0]}")
  saved_traps=$(trap -p INT TERM)
  trap 'seuil_migrate_cleanup; exit 130' INT
  trap 'seuil_migrate_cleanup; exit 143' TERM
  SEUIL_MIGRATE_CID=$(docker create -i ${options[@]+"${options[@]}"} "$image" "$@" </dev/null) || rc=$?
  if [ "$rc" = 0 ]; then
    for name in ${networks[@]+"${networks[@]:1}"}; do docker network connect "$name" "$SEUIL_MIGRATE_CID" </dev/null >/dev/null || rc=1; done
    if [ "$rc" = 0 ]; then
      docker start -ai "$SEUIL_MIGRATE_CID" && out_rc=0 || out_rc=$?
      rc=$out_rc
    fi
  fi
  seuil_migrate_cleanup
  trap - INT TERM
  eval "$saved_traps"
  return "$rc"
}
seuil_migrate_cleanup() {
  [ -n "${SEUIL_MIGRATE_CID:-}" ] && docker rm -f -v "$SEUIL_MIGRATE_CID" </dev/null >/dev/null 2>&1
  SEUIL_MIGRATE_CID=""
}

# seuil_db_tool COMMANDE… : la commande dans le conteneur choisi ; SEUIL_ENV_READ y désigne env_read.sh. mysql : exec
# dans le conteneur qui tourne ; migrate : seuil_migrate_run (conteneur jetable, aucune option récente de Compose).
seuil_db_tool() {
  if [ "$SEUIL_DB_TOOL" = mysql ]; then
    compose exec -T -e "SEUIL_ENV_READ=${SEUIL_DB_ENV_READ}" mysql "$@"
  else
    seuil_migrate_run -e "SEUIL_ENV_READ=${SEUIL_DB_ENV_READ}" -- "$@"
  fi
}

# seuil_db_preflight_sql [OPTIONS mysql…] : l'entrée standard porte la configuration (seuil.env et migration.env de
# l'archive, lus comme DONNÉES par env_read.sh) ; lance mysql avec le compte de migration, avant toute écriture
# (bin/community-restore, lot du 11/12, item 15). Là où l'application se connectera : image du service
# migrate, ses réseaux tels que « docker compose config » les résout (défaut et surcouches ; ceux qui existent déjà,
# réseaux externes d'une autre pile compris ; un réseau propre au projet pas encore créé est un pont NAT comme le réseau
# par défaut de Docker, utilisé à sa place), ses extra_hosts, ses dns et l'autorité de la base (fichier lié en
# lecture seule, comme pour migrate ; revue de code 07:08). AUCUN volume monté ni créé : « docker create »
# puis « docker start », jamais « compose run » (qui crée les volumes nommés du service, mesuré ; Axionyx 07h59 :
# un outil de restauration ne supprime jamais de volume). Seul le conteneur jetable est retiré, aussi sur INT et TERM.
# Mot de passe par MYSQL_PWD, jamais en argument.
SEUIL_PREFLIGHT_CID=""
seuil_db_preflight_cleanup() {
  # -v : volumes ANONYMES de ce seul conteneur (une image qui déclare VOLUME en crée un par conteneur ; mesuré au rejeu
  # avec une image tirée de mysql) ; aucun volume nommé n'y est jamais monté, aucun n'est touché.
  [ -z "$SEUIL_PREFLIGHT_CID" ] || docker rm -f -v "$SEUIL_PREFLIGHT_CID" </dev/null >/dev/null 2>&1 || true
  SEUIL_PREFLIGHT_CID=""
}
seuil_db_preflight_sql() {
  local conf image line networks=() options=() name out rc=0 saved_traps
  conf=$(compose config --format json 2>/dev/null | seuil_tool ruby -rjson -e '
    c = JSON.parse($stdin.read); m = c.dig("services", "migrate") or abort("service migrate absent")
    plain = ->(v) { v.to_s.gsub("$$", "$") } # $ échappé en $$ par « compose config » (revue de code 08:22)
    puts "image #{m.fetch("image")}"
    case (mode = m["network_mode"])
    when nil then nil
    when "host", "none", "bridge" then puts "netmode #{mode}"
    else abort("network_mode « #{mode} » du service migrate non pris en charge par les scripts : retirez-le de la surcouche")
    end
    puts "user #{plain.(m["user"])}" if m["user"]
    nets = m["networks"].is_a?(Hash) ? m["networks"].keys : Array(m["networks"])
    nets = [ "default" ] if nets.empty? && mode.nil?
    nets.each { |k| puts "network #{c.dig("networks", k, "name") || k}" }
    hosts = m["extra_hosts"]
    (hosts.is_a?(Hash) ? hosts.map { |h, ip| "#{h}:#{Array(ip).first}" } : Array(hosts)).each { |h| puts "host #{plain.(h).sub("=", ":")}" }
    Array(m["dns"]).each { |d| puts "dns #{plain.(d)}" }
    ca = Array(m["volumes"]).find { |v| v["target"] == "/run/seuil/db-ca.pem" && v["type"] == "bind" }
    puts "ca #{plain.(ca["source"])}" if ca') || { echo "compose.community.yaml : service migrate illisible" >&2; return 1; }
  while IFS= read -r line; do
    case "$line" in
      "image "*) image=${line#image } ;;
      "network "*) docker network inspect "${line#network }" </dev/null >/dev/null 2>&1 && networks+=("${line#network }") ;;
      "host "*) options+=(--add-host "${line#host }") ;;
      "dns "*) options+=(--dns "${line#dns }") ;;
      "netmode "*) options+=(--network "${line#netmode }") ;;
      "user "*) options+=(--user "${line#user }") ;;
      # Autorité de la base (SEUIL_DB_CA_FILE, /dev/null sinon) : un FICHIER lié en lecture seule, jamais un volume.
      "ca "*) options+=(--mount "type=bind,source=${line#ca },target=/run/seuil/db-ca.pem,readonly") ;;
    esac
  done <<<"$conf"
  [ -n "${image:-}" ] || { echo "image du service migrate introuvable" >&2; return 1; }
  seuil_image_ready "$image" migrate || return 1
  [ "${#networks[@]}" -gt 0 ] && options+=(--network "${networks[0]}")
  saved_traps=$(trap -p INT TERM)
  trap 'seuil_db_preflight_cleanup; exit 130' INT
  trap 'seuil_db_preflight_cleanup; exit 143' TERM
  SEUIL_PREFLIGHT_CID=$(docker create -i --entrypoint sh ${options[@]+"${options[@]}"} "$image" -c \
    '. /app/docker/mysql/env_read.sh; cfg=$(cat); g() { printf "%s\n" "$cfg" | seuil_env_get "$1"; }
     MYSQL_PWD=$(g SEUIL_DATABASE_ADMIN_PASSWORD) && h=$(g DB_HOST) && pt=$(g DB_PORT) && u=$(g SEUIL_DATABASE_ADMIN_USER) || exit 1
     export MYSQL_PWD; exec mysql "-h$h" "-P$pt" "-u$u" "$@"' sh --skip-system-command -N -B "$@" </dev/null) || rc=$?
  if [ "$rc" = 0 ]; then
    for name in "${networks[@]:1}"; do docker network connect "$name" "$SEUIL_PREFLIGHT_CID" </dev/null >/dev/null || rc=1; done
    [ "$rc" != 0 ] || out=$(docker start -ai "$SEUIL_PREFLIGHT_CID" 2>/dev/null) || rc=$?
  fi
  seuil_db_preflight_cleanup
  trap - INT TERM
  eval "$saved_traps"
  printf '%s\n' "${out:-}"
  return "$rc"
}
