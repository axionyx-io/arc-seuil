# shellcheck shell=sh
# Lecteur shell des fichiers écrits par Seuil::EnvFile (lib/seuil/env_file.rb) : /config/seuil.env et
# /migration/migration.env, une ligne CLÉ='valeur', chaque apostrophe de la valeur écrite '\''. Les valeurs sont lues
# comme des DONNÉES (awk POSIX : ni source, ni eval, ni développement), avec la grammaire de EnvFile::LINE : on retire
# d'abord les apostrophes extérieures, PUIS '\'' redevient '. La dernière ligne d'une clé l'emporte (EnvFile.parse).
# Une ligne de la clé hors grammaire fait ÉCHOUER la lecture (EnvFile lève Invalid). Sert sur l'hôte
# (lib/seuil/backup_common.sh) et dans le conteneur mysql (monté en lecture seule par compose.community.yaml).

# seuil_env_get CLÉ < FICHIER : imprime la valeur SANS saut de ligne final (une valeur n'en contient jamais : EnvFile
# refuse \r, \n et \0) ; rien si la clé est absente.
seuil_env_get() {
  case "$1" in "" | *[!A-Z0-9_]*) echo "clé invalide : $1" >&2; return 2 ;; esac
  awk -v key="$1" '
    index($0, key "=") == 1 {
      rest = substr($0, length(key) + 2)
      if (rest !~ /^\047([^\047]|\047\\\047\047)*\047$/) { bad = 1; next }
      value = substr(rest, 2, length(rest) - 2)
      gsub(/\047\\\047\047/, "\047", value)
      found = 1; last = value
    }
    END {
      if (bad) { print "ligne illisible dans le fichier de configuration (" key ")" > "/dev/stderr"; exit 3 }
      if (found) printf "%s", last
    }'
}

# seuil_mysql_exec_admin SEUIL_ENV MIGRATION_ENV PROGRAMME [ARGUMENTS…] : lance mysql ou mysqldump avec le compte de
# migration vers DB_HOST:DB_PORT, valeurs lues comme données ; mot de passe par MYSQL_PWD (exporté depuis une variable
# déjà lue), jamais sur la ligne de commande. La substitution $(…) ne retire qu'un saut de ligne final, que la valeur
# n'a jamais.
seuil_mysql_exec_admin() {
  seuil_cfg=$1 seuil_mig=$2 seuil_prog=$3
  shift 3
  seuil_host=$(seuil_env_get DB_HOST <"$seuil_cfg") || return 1
  seuil_port=$(seuil_env_get DB_PORT <"$seuil_cfg") || return 1
  seuil_user=$(seuil_env_get SEUIL_DATABASE_ADMIN_USER <"$seuil_cfg") || return 1
  seuil_pw=$(seuil_env_get SEUIL_DATABASE_ADMIN_PASSWORD <"$seuil_mig") || return 1
  [ -n "$seuil_host" ] && [ -n "$seuil_port" ] && [ -n "$seuil_user" ] && [ -n "$seuil_pw" ] ||
    { echo "DB_HOST, DB_PORT, SEUIL_DATABASE_ADMIN_USER ou son mot de passe absent de la configuration" >&2; return 1; }
  MYSQL_PWD=$seuil_pw
  export MYSQL_PWD
  exec "$seuil_prog" "-h$seuil_host" "-P$seuil_port" "-u$seuil_user" "$@"
}
