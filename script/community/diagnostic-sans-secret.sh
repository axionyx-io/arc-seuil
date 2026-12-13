# Sourcé par script/community/essai (lot du 11/12, item 2) : un diagnostic n'est imprimé que s'il ne contient AUCUNE
# valeur secrète connue.
# seuil_diag_sans_secret DIAG ENV… [-- VALEUR…] :
#   DIAG : le texte du diagnostic (état des services, fin des journaux) ;
#   ENV… : les fichiers de configuration au format de Seuil::EnvFile (KEY='valeur', chaque apostrophe écrite '\''),
#     TOUS : seuil.env ET migration.env (ConfigStore::MIGRATION_KEYS, MYSQL_ROOT_PASSWORD et
#     SEUIL_DATABASE_ADMIN_PASSWORD, ne sont QUE dans migration.env ; revue de code 07:59) ;
#   VALEUR… : d'autres secrets connus de l'appelant (mot de passe de l'administrateur…).
# Une valeur est secrète si sa clé contient PASSWORD, SECRET, KEY, TOKEN ou SALT ; elle compte dès 6 caractères (en
# deçà, une recherche dans des journaux ne prouve rien). Un fichier ENV illisible ou vide RETIENT le diagnostic (absence
# de secret non vérifiable). Si une valeur secrète est dans DIAG, rien de DIAG n'est imprimé : seule la liste des CLÉS
# en cause l'est, et la fonction rend 1. Sinon DIAG est imprimé tel quel, rendu 0.
seuil_diag_sans_secret() {
  local diag=$1 env line key value i=0
  shift
  local envs=() found=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  [ "${1:-}" = "--" ] && shift
  if [ "${#envs[@]}" -eq 0 ]; then
    echo "   diagnostic RETENU, non imprimé : aucun fichier de configuration à comparer"
    return 1
  fi
  for env in "${envs[@]}"; do
    if [ ! -r "$env" ] || [ ! -s "$env" ]; then
      echo "   diagnostic RETENU, non imprimé : $(basename "$env") illisible, absence de secret non vérifiable"
      return 1
    fi
    while IFS= read -r line || [ -n "$line" ]; do
      [[ $line =~ ^([A-Z0-9_]+)=\'(.*)\'$ ]] || continue
      key=${BASH_REMATCH[1]}
      value=${BASH_REMATCH[2]//\'\\\'\'/\'}
      [[ $key =~ (PASSWORD|SECRET|KEY|TOKEN|SALT) ]] || continue
      [ "${#value}" -ge 6 ] || continue
      grep -qF -- "$value" "$diag" && found+=("$key")
    done <"$env"
  done
  for value in "$@"; do
    i=$((i + 1))
    [ "${#value}" -ge 6 ] && grep -qF -- "$value" "$diag" && found+=("secret n°${i} de l'essai")
  done
  if [ "${#found[@]}" -gt 0 ]; then
    echo "   diagnostic RETENU, non imprimé : il contient la valeur de ${found[*]}"
    return 1
  fi
  cat "$diag"
}
