# Sourcé par script/community/essai et script/community/essai-base-externe (lot du 11/12, item 8) : relevé AVANT la
# sauvegarde et APRÈS la restauration, comparé ligne à ligne (script/community/releve-restauration.rb). Exige du
# script appelant : dc, ok, ko, root, work.
# RAILS_LOG_LEVEL=warn : en production, Rails journalise sur la SORTIE STANDARD (config/environments/production.rb) ; au
# niveau info, chaque pièce relue y ajoutait « EncryptedDisk Storage … Downloaded file » horodaté, et le relevé avant ne
# pouvait jamais égaler le relevé après (dind du 11/12 sur 891eac3c : seule différence, ces 6 lignes de journal).
releve_rb() { dc exec -T -e RAILS_LOG_LEVEL=warn web bin/rails runner /dev/stdin "$@" <"${root}/script/community/releve-restauration.rb"; }
# Liste des triggers par le compte de MIGRATION (droit TRIGGER requis pour les voir), par la même voie que
# bin/community-restore : seuil_migrate_run (lib/seuil/backup_common.sh, docker create/start, volumes existants), jamais
# « compose run » (option --pull inconnue avant Compose 2.32, progression de construction sur stdout ; Axionyx 09h12).
compose() { dc "$@"; }
# shellcheck source=lib/seuil/backup_common.sh
. "${root}/lib/seuil/backup_common.sh"
releve_triggers_rb() {
  seuil_migrate_run -e RAILS_LOG_LEVEL=warn -e SEUIL_DATABASE_ROLE=admin -e SEUIL_MIGRATION_FILE=/migration/migration.env -- \
    bin/rails runner /dev/stdin liste_triggers <"${root}/script/community/releve-restauration.rb" 2>/dev/null
}
# Relevé complet : celui du compte de l'application, puis les triggers (compte de migration).
releve_complet() { releve_rb releve "$@" && releve_triggers_rb; }
# Valeur d'un champ « clé=valeur » d'une ligne du relevé.
releve_champ() { grep -E "^$1( |$)" "$2" | head -1 | grep -oE "$3=[^ ]*" | cut -d= -f2; }

releve_avant() {
  releve_rb seed | grep -qx SEMIS_OK || ko "semis de l'essai (visites, passages, signatures) en échec"
  releve_complet >"$work/releve-avant.txt" || ko "relevé avant sauvegarde illisible"
  echo "   relevé avant pris à $(date -u +%H:%M:%SZ)"
  sed 's/^/   avant : /' "$work/releve-avant.txt"
  local f="$work/releve-avant.txt" n
  for table in users role_assignments visitors visits check_ins signatures audit_events active_storage_blobs; do
    n=$(releve_champ "table ${table}" "$f" lignes); [ "${n:-0}" -ge 1 ] || ko "témoin : table ${table} vide avant la sauvegarde"
  done
  [ "$(releve_champ "table visits" "$f" lignes)" -ge 3 ] && [ "$(releve_champ "table signatures" "$f" lignes)" -ge 3 ] ||
    ko "semis : moins de 3 visites ou 3 signatures"
  ! grep -q "ok=false" "$f" && grep -q "^audit chaine acme ok=true" "$f" && grep -q "^delta audit chaine_globale ok=true" "$f" &&
    grep -qx "delta audit lignes_apres=0 actions=" "$f" || ko "chaîne d'audit non vérifiée avant la sauvegarde"
  [ "$(grep -c '^trigger ' "$f")" -ge 8 ] || ko "moins de 8 triggers avant la sauvegarde"
  n=$(releve_champ storage "$f" pieces_relues); [ "${n:-0}" -ge 3 ] && [ "$n" = "$(releve_champ storage "$f" conformes)" ] ||
    ko "pièces du storage non relues ou non conformes avant la sauvegarde"
  ok "relevé avant : $(releve_champ 'table visits' "$f" lignes) visites, $(releve_champ 'table check_ins' "$f" lignes) passages, $(releve_champ 'table signatures' "$f" lignes) signatures, $(releve_champ 'table audit_events' "$f" lignes) événements d'audit, $(grep -c '^trigger ' "$f") triggers, ${n} pièces relues"
}

releve_apres() {
  local upto; upto=$(releve_champ "table audit_events" "$work/releve-avant.txt" jusqua_id)
  [ "${upto:-0}" -ge 1 ] || ko "dernier id du journal absent du relevé avant"
  releve_complet "$upto" >"$work/releve-apres.txt" || ko "relevé après restauration illisible"
  echo "   relevé après pris à $(date -u +%H:%M:%SZ)"
  sed 's/^/   après : /' "$work/releve-apres.txt"
  # Lignes stables : identiques (audit_events jusqu'au dernier id d'avant compris, empreintes égales).
  diff <(grep -v '^delta ' "$work/releve-avant.txt") <(grep -v '^delta ' "$work/releve-apres.txt") >"$work/releve.diff" &&
    ok "relevé après restauration IDENTIQUE ($(grep -vc '^delta ' "$work/releve-apres.txt") lignes stables : comptes et empreintes de contenu, audit_events jusqu'à l'id ${upto}, ancres des entités, chaînes vérifiées, triggers, storage relu)" ||
    ko "relevé après restauration DIFFÉRENT : $(head -6 "$work/releve.diff" | tr '\n' ' ')"
  # Delta : exactement backup.restored (chaîne globale) ; chaîne et ancre globales à +1, vérifiées de bout en bout.
  local g0 g1 a0 a1
  g0=$(releve_champ "delta audit chaine_globale" "$work/releve-avant.txt" evenements); g1=$(releve_champ "delta audit chaine_globale" "$work/releve-apres.txt" evenements)
  a0=$(releve_champ "delta audit chaine_globale" "$work/releve-avant.txt" ancre); a1=$(releve_champ "delta audit chaine_globale" "$work/releve-apres.txt" ancre)
  grep -qx "delta audit lignes_apres=1 actions=backup.restored" "$work/releve-apres.txt" &&
    grep -q "^delta audit chaine_globale ok=true .* tronquee=false$" "$work/releve-apres.txt" &&
    [ "$g1" = "$((g0 + 1))" ] && [ "$a1" = "$((a0 + 1))" ] &&
    ok "journal : exactement UNE ligne après l'id ${upto} (backup.restored) ; chaîne globale vérifiée ${g0} → ${g1} événements, ancre ${a0} → ${a1}" ||
    ko "delta du journal : $(grep '^delta ' "$work/releve-apres.txt" | tr '\n' ' ') (avant : ${g0} événements, ancre ${a0})"
  releve_rb triggers >"$work/triggers.txt" || ko "contrôle des triggers illisible"
  sed 's/^/   triggers : /' "$work/triggers.txt"
  local n # total du journal : jusqu'à l'id d'avant, plus le delta (backup.restored)
  n=$(( $(releve_champ "table audit_events" "$work/releve-apres.txt" lignes) + $(releve_champ "delta audit" "$work/releve-apres.txt" lignes_apres) ))
  grep -q "^temoin SELECT accepte lignes=${n}$" "$work/triggers.txt" &&
    grep -q "^temoin INSERT accepte lignes=$((n + 1))$" "$work/triggers.txt" &&
    grep -q "^UPDATE refuse append-only" "$work/triggers.txt" && grep -q "^DELETE refuse append-only" "$work/triggers.txt" &&
    grep -q "^apres annulation lignes=${n}$" "$work/triggers.txt" && ! grep -q "ACCEPTE" "$work/triggers.txt" &&
    ok "après restauration, compte de l'application : SELECT et INSERT acceptés (témoins), UPDATE et DELETE sur audit_events REFUSÉS (trigger)" ||
    ko "triggers d'ajout seul après restauration : $(tr '\n' ' ' <"$work/triggers.txt")"
  releve_complet "$upto" >"$work/releve-controle.txt"
  echo "   relevé de contrôle pris à $(date -u +%H:%M:%SZ)"
  diff "$work/releve-apres.txt" "$work/releve-controle.txt" >"$work/releve-controle.diff" && ok "transaction du contrôle annulée : relevé inchangé" ||
    ko "le contrôle des triggers a laissé une trace : $(grep '^[<>]' "$work/releve-controle.diff" | cut -c1-160 | tr '\n' ' ')"
}
