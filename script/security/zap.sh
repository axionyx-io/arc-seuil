#!/usr/bin/env bash
# Analyse OWASP ZAP d'Arc Seuil (SECU-07, recette du lot 3) :
#   script/security/zap.sh            référence (sans session) puis authentifiée (administrateur de démonstration)
# Cible : l'application en mode PRODUCTION (ressources Vite construites, CSP et en-têtes de production), servie par un
# conteneur jetable du réseau compose courant, sur la base de développement (données de démonstration Acme/Globex ;
# `bin/setup` d'abord). HTTPS est assuré en production par le proxy : ici SEUIL_FORCE_SSL=false (HSTS et redirection
# sont prouvés par spec/security/production_config_spec.rb). Analyse de référence de ZAP : exploration (classique et
# AJAX pour l'application Vue) et règles PASSIVES seulement, sans attaque ni écriture.
# Rapports : tmp/zap/<date>/{reference,authentifiee}.{html,json,md} ; résumé par niveau de risque à la fin.
# Images : zaproxy/zap-stable (version épinglée), image de l'application. Rien n'est publié, aucun service extérieur visé.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$(pwd)
export UID GID="$(id -g)"
zap_image="zaproxy/zap-stable:${SEUIL_ZAP_VERSION:-2.16.1}"
network="${SEUIL_ZAP_NETWORK:-seuil_default}"
target="seuil-zap-target"
out="${root}/tmp/zap/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$out"
chmod 777 "$out" # l'image ZAP écrit sous son propre compte (zap)

cleanup() { docker rm -f "$target" >/dev/null 2>&1 || true; }
trap cleanup EXIT

echo "== Cible : Arc Seuil en production (${target})"
docker compose up -d --wait mysql >/dev/null
# Annuaire : l'OpenLDAP du projet (profil ldap), jamais l'annuaire factice, refusé au démarrage en production
# (Seuil::Adapters.production_guard!) ; contrôle d'accès, intranet, SMS et Teams « none » (non reliés).
docker compose --profile ldap up -d --wait openldap >/dev/null
ldap_password=$(sed -n 's/^LDAP_USER_PASSWORD=//p' .env | tail -n 1)
ldap_password=${ldap_password:-acme-demo-password}
docker compose run -d --rm --name "$target" --no-deps \
  -e RAILS_ENV=production -e SEUIL_DIRECTORY_ADAPTER=ldap -e SEUIL_ACCESS_CONTROL_ADAPTER=none -e SEUIL_INTRANET_ADAPTER=none \
  -e SEUIL_SMS_ADAPTER=none -e SEUIL_TEAMS_ADAPTER=none -e SEUIL_HOST="$target" -e SEUIL_FORCE_SSL=false -e SEUIL_ASSUME_SSL=false \
  -e SEUIL_DATABASE_NAME=seuil_development -e RAILS_LOG_LEVEL=warn -e VITE_RUBY_AUTO_BUILD=false \
  web sh -c 'bin/vite build >/dev/null 2>&1 && exec bin/rails server -b 0.0.0.0 -p 3400' >/dev/null
for _ in $(seq 1 120); do
  docker exec "$target" curl -fsS -o /dev/null "http://localhost:3400/up" -H "Host: ${target}" 2>/dev/null && break
  sleep 2
done
docker exec "$target" curl -fsS -o /dev/null "http://localhost:3400/up" -H "Host: ${target}" || { echo "cible injoignable" >&2; exit 1; }

echo "== Session d'administrateur de démonstration (b.keller)"
jar=$(docker exec "$target" mktemp)
form=$(docker exec "$target" curl -fsS -c "$jar" -b "$jar" -H "Host: ${target}" "http://localhost:3400/app/session/new")
csrf=$(printf '%s' "$form" | sed -n 's/.*name="authenticity_token" value="\([^"]*\)".*/\1/p' | head -n 1)
docker exec "$target" curl -fsS -o /dev/null -c "$jar" -b "$jar" -H "Host: ${target}" "http://localhost:3400/app/session" \
  --data-urlencode "authenticity_token=${csrf}" --data-urlencode "session[login]=b.keller" \
  --data-urlencode "session[password]=${ldap_password}"
cookie=$(docker exec "$target" sh -c "awk '\$6 == \"seuil_session\" {print \$7}' $jar")
[ -n "$cookie" ] || { echo "connexion de démonstration impossible" >&2; exit 1; }

zap() {
  local name="$1" url="$2"
  shift 2
  docker run --rm --network "$network" -v "${out}:/zap/wrk:rw" "$zap_image" zap-baseline.py -t "$url" -j -m 3 -I \
    -r "${name}.html" -J "${name}.json" -w "${name}.md" "$@" >"${out}/${name}.log" 2>&1 || true
}

echo "== Analyse de référence (sans session) : /app, /kiosk, /visit, /api/v1"
for path in app kiosk visit/invalide api/v1/ping; do
  zap "reference-${path//\//-}" "http://${target}:3400/${path}"
done

echo "== Analyse authentifiée (cookie de session administrateur)"
zap authentifiee "http://${target}:3400/app" -z "-config replacer.full_list(0).description=session \
  -config replacer.full_list(0).enabled=true -config replacer.full_list(0).matchtype=REQ_HEADER \
  -config replacer.full_list(0).matchstr=Cookie -config replacer.full_list(0).regex=false \
  -config replacer.full_list(0).replacement=seuil_session=${cookie}"

echo "== Résumé (alertes par niveau de risque : 3 haut, 2 moyen, 1 bas, 0 information)"
for report in "$out"/*.json; do
  printf '%s : ' "$(basename "$report" .json)"
  docker run --rm -i --network none --entrypoint /usr/local/bin/ruby seuil-dev:local -rjson -e '
    alerts = JSON.parse($stdin.read).fetch("site", []).flat_map { |s| s["alerts"] }
    counts = alerts.group_by { |a| a["riskcode"] }.transform_values(&:size)
    puts (0..3).to_a.reverse.map { |r| "#{r}:#{counts.fetch(r.to_s, 0)}" }.join(" ")
    alerts.select { |a| a["riskcode"].to_i >= 1 }.each { |a| puts "  [#{a["riskcode"]}] #{a["alert"]} (#{a["count"]})" }' <"$report"
done
echo "== Rapports : ${out}"
