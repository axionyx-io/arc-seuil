#!/bin/bash
# Point d'entrée du service mysql de compose.community.yaml (10/12, Axionyx 13h50) : les variables dont l'image mysql
# et docker/mysql/init.sh ont besoin sont LUES COMME DONNÉES (env_read.sh) dans seuil.env et migration.env, jamais
# sourcées. Puis la commande du service (docker-entrypoint.sh mysqld …). Une clé ABSENTE n'est pas exportée et
# n'arrête rien ici (revue de code 13h01, réserve a) : elle n'est exigée qu'à la création du volume, par l'image
# (MYSQL_ROOT_PASSWORD) et par init.sh ; un redémarrage sur un volume existant n'en a pas besoin. Une ligne illisible
# arrête toujours (fichier refusé, comme par l'application).
set -euo pipefail
. "${SEUIL_ENV_READ:-/usr/local/lib/seuil/env_read.sh}"
config=${SEUIL_CONFIG_DIR:-/config}/seuil.env
migration=${SEUIL_MIGRATION_DIR:-/migration}/migration.env
for key in MYSQL_ROOT_PASSWORD SEUIL_DATABASE_ADMIN_PASSWORD; do
  value=$(seuil_env_get "$key" <"$migration") || exit 1
  [ -z "$value" ] || export "$key=$value"
done
for key in SEUIL_DATABASE_USER SEUIL_DATABASE_PASSWORD SEUIL_DATABASE_ADMIN_USER; do
  value=$(seuil_env_get "$key" <"$config") || exit 1
  [ -z "$value" ] || export "$key=$value"
done
exec "$@"
