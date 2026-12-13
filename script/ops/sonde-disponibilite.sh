#!/usr/bin/env bash
# Sonde de disponibilité EXTERNE de l'édition Cloud (DISP-01). À lancer chaque minute depuis une machine qui n'héberge
# PAS Arc Seuil (une sonde sur le même serveur tomberait avec lui), par cron :
#   * * * * * SEUIL_OPS_TOKEN_FILE=/etc/arc-seuil-sonde/jeton /opt/sonde/sonde-disponibilite.sh https://seuil.exemple.ch /var/lib/sonde/mesures.jsonl
# Une mesure = GET /up (200 attendu) puis, si SEUIL_OPS_TOKEN_FILE est posé, GET /up/jobs (« "status":"ok" » attendu) ;
# un échec est confirmé par un second essai 10 s plus tard avant d'être écrit (une perte de paquet isolée n'est pas une
# panne). Écrit TOUJOURS une ligne JSON valide par mesure :
#   {"at":"…Z","ok":true|false,"ms":…,"check":"up|jobs","code":"200"}
# « code » est une chaîne de trois chiffres ; « 000 » = hôte injoignable (refus, DNS, délai, TLS) = indisponible.
# Jeton d'exploitation (SEUIL_OPS_TOKEN de l'instance) : lu dans un FICHIER 0600 ou 0400 (SEUIL_OPS_TOKEN_FILE), passé à
# curl par un fichier d'en-tête temporaire (-H @fichier), jamais en argument (visible dans ps) ; refusé sur une base
# http:// (le jeton ne circule qu'en TLS). Réglage du jeton fautif : /up mesuré quand même, /up/jobs écrit en échec,
# sortie 2. L'ancienne variable SEUIL_OPS_TOKEN est ignorée avec un avertissement. Verrou <fichier>.lock (flock) : une
# mesure à la fois. Aucune donnée personnelle : seules les pages de santé sont lues. Délai borné à 10 s par appel.
set -euo pipefail

base="${1:?usage : sonde-disponibilite.sh https://hôte fichier.jsonl}"
out="${2:?usage : sonde-disponibilite.sh https://hôte fichier.jsonl}"
token_file="${SEUIL_OPS_TOKEN_FILE:-}"
header_file=""
token_error=""

# Une seule mesure à la fois (une mesure lente ne chevauche pas la suivante ; la minute sautée reste « non mesurée »).
exec 9>>"${out}.lock"
flock -n 9 || exit 0

[ -z "${SEUIL_OPS_TOKEN:-}" ] || echo "sonde-disponibilite : SEUIL_OPS_TOKEN est ignorée ; poser SEUIL_OPS_TOKEN_FILE (fichier 0600)" >&2

# Erreur de réglage du jeton : /up est QUAND MÊME mesuré, /up/jobs est écrit en échec (« 000 ») et la sonde sort en 2
# (courrier du cron) ; la mesure ne se tait jamais à cause d'un réglage.
if [ -n "$token_file" ]; then
  if [[ "$base" != https://* ]]; then
    token_error="jeton refusé sur une base non https (${base})"
  elif [ ! -r "$token_file" ]; then
    token_error="fichier de jeton illisible (${token_file})"
  elif [[ ! "$(stat -c %a "$token_file")" =~ ^[46]00$ ]]; then
    token_error="le fichier de jeton doit être en 0600 ou 0400 (${token_file})"
  else
    header_file="$(umask 077 && mktemp)"
    trap 'rm -f "$header_file"' EXIT
    # printf est interne au shell : le jeton n'apparaît dans aucune ligne de commande.
    printf 'Authorization: Bearer %s\n' "$(tr -d '\r\n' < "$token_file")" > "$header_file"
  fi
fi

probe() { # $1 = chemin ; écrit le corps puis une dernière ligne « code durée_s »
  local path="$1" auth=() # ${auth[@]+…} : un tableau vide sous set -u casse bash < 4.4
  [ "$path" = "/up/jobs" ] && [ -n "$header_file" ] && auth=(-H "@${header_file}")
  curl -sS -m 10 -o /dev/stdout -w '\n%{http_code} %{time_total}' ${auth[@]+"${auth[@]}"} "${base}${path}" 2>/dev/null || printf '\n000 10'
}

check() { # $1 = chemin ; renvoie 0 si sain ; pose last_code (3 chiffres) et ms (entier)
  local raw body code secs
  raw="$(probe "$1")"
  body="$(printf '%s' "$raw" | head -n -1)"
  read -r code secs < <(printf '%s\n' "$raw" | tail -n 1) || true
  [[ "${code:-}" =~ ^[0-9]{3}$ ]] || code="000"
  [[ "${secs:-}" =~ ^[0-9]+([.][0-9]+)?$ ]] || secs="10"
  ms=$(awk -v s="$secs" 'BEGIN { printf "%d", s * 1000 }')
  last_code="$code"
  [ "$code" = "200" ] || return 1
  [ "$1" != "/up/jobs" ] || printf '%s' "$body" | grep -q '"status":"ok"'
}

write() { # $1 = heure, $2 = ok, $3 = ms, $4 = nom, $5 = code
  printf '{"at":"%s","ok":%s,"ms":%d,"check":"%s","code":"%s"}\n' "$1" "$2" "$3" "$4" "$5" >> "$out"
}

measure() { # $1 = chemin, $2 = nom ; l'heure est celle du DÉBUT de la mesure
  local ok=true at
  at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if ! check "$1"; then
    sleep "${SEUIL_PROBE_RETRY_SECONDS:-10}"
    check "$1" || ok=false
  fi
  write "$at" "$ok" "$ms" "$2" "$last_code"
}

measure /up up
if [ -n "$token_error" ]; then
  write "$(date -u +%Y-%m-%dT%H:%M:%SZ)" false 0 jobs 000
  echo "sonde-disponibilite : ${token_error} ; /up/jobs écrit en échec" >&2
  exit 2
fi
[ -z "$header_file" ] || measure /up/jobs jobs
