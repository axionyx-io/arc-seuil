#!/bin/bash
# Exécuté par l'image mysql à la création du volume, et rejoué (idempotent) par bin/setup sur un volume
# existant. Deux comptes, aucun mot de passe dans le dépôt (ADR-0006, recette v2 du 22/10) :
#   - SEUIL_DATABASE_ADMIN_USER : migrations, chargement du schéma, dump (DDL : CREATE/ALTER/DROP/TRIGGER…) ;
#   - SEUIL_DATABASE_USER       : l'application (DML seulement). Sans DROP, il ne peut ni TRUNCATE ni DROP
#     audit_events ; sans ALTER/TRIGGER, il ne peut pas retirer les triggers append-only.
# Mots de passe saisis dans l'assistant (base externe : tout caractère imprimable, apostrophe et antislash compris) ou
# venus d'une archive (revue de code 13h01, Axionyx 14h01) : JAMAIS interpolés bruts dans le SQL exécuté par root. Chaque valeur
# devient un littéral MySQL échappé (antislash doublé PUIS apostrophe doublée), valable seulement si le sql_mode de la
# session N'A PAS NO_BACKSLASH_ESCAPES : mesuré avant, refus sinon. Noms de compte : jeu de l'assistant
# (Forms::DB_USER), refus sinon. Mot de passe root par MYSQL_PWD, jamais sur la ligne de commande.
set -euo pipefail
: "${SEUIL_DATABASE_USER:=seuil}"
: "${SEUIL_DATABASE_PASSWORD:?SEUIL_DATABASE_PASSWORD manquant}"
: "${SEUIL_DATABASE_ADMIN_USER:=seuil_admin}"
: "${SEUIL_DATABASE_ADMIN_PASSWORD:?SEUIL_DATABASE_ADMIN_PASSWORD manquant}"
export MYSQL_PWD="${MYSQL_ROOT_PASSWORD}"
# Longueurs en CARACTÈRES et en octets (revue de code 13h09) : locale UTF-8 vérifiée (en locale C, « é » compte 2) ; mysql en utf8mb4 (les
# octets du mot de passe stocké = ceux qu'envoie l'application, utf8mb4).
export LC_ALL=C.UTF-8
probe=é
[ "${#probe}" = 1 ] || { echo "locale C.UTF-8 indisponible : longueurs non garanties, comptes NON créés" >&2; exit 1; }
for user in "$SEUIL_DATABASE_USER" "$SEUIL_DATABASE_ADMIN_USER"; do
  [[ "$user" =~ ^[A-Za-z0-9_.-]{1,32}$ ]] || { echo "nom de compte MySQL refusé (lettres, chiffres, _ . - ; 32 au plus)" >&2; exit 1; }
done
# MySQL 8.4.11 (caching_sha2_password) refuse un mot de passe de plus de 256 OCTETS (mesuré le 10/12 : ERROR 1396 à
# 257) : 200 caractères au plus ET 256 octets au plus (un « é » compte 2, un emoji 4).
for value in "$SEUIL_DATABASE_PASSWORD" "$SEUIL_DATABASE_ADMIN_PASSWORD"; do
  bytes=$(LC_ALL=C; printf %s "${#value}")
  [[ "$value" =~ ^[^[:cntrl:]]{1,200}$ ]] && ((bytes <= 256)) ||
    { echo "mot de passe MySQL refusé (1 à 200 caractères, 256 octets au plus, sans caractère de contrôle)" >&2; exit 1; }
done
mode=$(mysql -uroot --default-character-set=utf8mb4 -N -B -e 'SELECT @@SESSION.sql_mode')
case ",${mode}," in *,NO_BACKSLASH_ESCAPES,*)
  echo "sql_mode contient NO_BACKSLASH_ESCAPES : échappement des mots de passe non garanti, comptes NON créés" >&2; exit 1 ;; esac
# Littéral SQL entre apostrophes : antislash doublé, PUIS apostrophe doublée (ordre obligatoire).
sql_string() { local s=${1//\\/\\\\}; s=${s//\'/\'\'}; printf "'%s'" "$s"; }
admin_user=$(sql_string "$SEUIL_DATABASE_ADMIN_USER"); admin_pw=$(sql_string "$SEUIL_DATABASE_ADMIN_PASSWORD")
app_user=$(sql_string "$SEUIL_DATABASE_USER"); app_pw=$(sql_string "$SEUIL_DATABASE_PASSWORD")
mysql -uroot --default-character-set=utf8mb4 <<SQL
CREATE USER IF NOT EXISTS ${admin_user}@'%' IDENTIFIED BY ${admin_pw};
ALTER USER ${admin_user}@'%' IDENTIFIED BY ${admin_pw};
GRANT ALL PRIVILEGES ON \`seuil\_%\`.* TO ${admin_user}@'%';
CREATE USER IF NOT EXISTS ${app_user}@'%' IDENTIFIED BY ${app_pw};
ALTER USER ${app_user}@'%' IDENTIFIED BY ${app_pw};
REVOKE ALL PRIVILEGES, GRANT OPTION FROM ${app_user}@'%';
GRANT SELECT, INSERT, UPDATE, DELETE ON \`seuil\_%\`.* TO ${app_user}@'%';
FLUSH PRIVILEGES;
SQL
echo "comptes MySQL : ${SEUIL_DATABASE_ADMIN_USER} (DDL), ${SEUIL_DATABASE_USER} (DML seulement)"
