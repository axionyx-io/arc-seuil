# ADR-0006 — Journal d'audit en ajout seul

Statut : proposed · Date : 2026-10-22 (complétée le 22/10 après la recette v2) · Exigences : SECU-06, ADM-10, SEC-03

## Contexte
Connexions, changements de rôles, exports, consultations de la liste de surveillance et purges doivent être
journalisés de façon inaltérable.

## Décision
- Table `audit_events` : acteur polymorphe + libellé, action (catalogue fermé `Seuil::Audit::ACTIONS`), objet,
  before/after chiffrés, IP, agent, identifiant de requête, horodatage.
- **Ajout seul à trois niveaux** : modèle `readonly?` après création et `before_destroy` qui lève ; triggers MySQL
  `BEFORE UPDATE` / `BEFORE DELETE` qui refusent (SIGNAL 45000), même en SQL direct ; schéma dumpé en SQL sans
  DEFINER pour rester rechargeable.
- **Chaîne d'empreintes** SHA-256 par entité (`prev_digest → digest`) plus une chaîne globale pour les
  événements sans entité (connexions avant choix d'entité) ; verrou `GET_LOCK` par chaîne contre les écritures
  concurrentes ; `Seuil::Audit.verify` et `bin/rails seuil:audit:verify` détectent toute rupture.
- Une seule porte d'écriture : `Seuil::Audit.record`.
- **Deux comptes MySQL** (recette v2 du 22/10, écart MEDIUM) : l'application se connecte avec un compte limité à
  SELECT/INSERT/UPDATE/DELETE sur `seuil_%` ; il ne peut ni `TRUNCATE` ni `DROP` `audit_events`, ni retirer les
  triggers (pas de privilège TRIGGER/ALTER/DROP). Les migrations, le chargement et le dump du schéma passent par
  `SEUIL_DATABASE_ADMIN_USER` (toute tâche `db:*`, ou `SEUIL_DATABASE_ROLE=admin`). Les triggers sont créés
  sous ce compte ; le dump est écrit sans `DEFINER` pour être rechargé par le compte de migration de chaque
  installation. `docker/mysql/init.sh` pose ces droits (idempotent, rejoué par `bin/setup`).
- **Ancre hors table** : `audit_anchors` (une ligne par chaîne : entité ou globale) tient le nombre d'événements
  et la dernière empreinte, mis à jour dans la transaction de chaque événement ; chaque écriture laisse aussi une
  trace `audit.anchor` dans le journal applicatif (compteur et empreinte, aucune donnée personnelle).
  `Seuil::Audit.verify` compare la chaîne à son ancre : table vidée ou raccourcie par un compte privilégié →
  `TRONQUÉ` dans `seuil:audit:verify`.

## Conséquences
Un enregistrement ne peut être ni modifié ni supprimé par l'application ni par un opérateur SQL ordinaire ; une
insertion forgée est détectée ; une table vidée est détectée (ancre). Un compte MySQL privilégié (migration,
root) reste capable de tout effacer, ancre comprise : la trace `audit.anchor` du journal applicatif, exportable
hors de la base, est la dernière ligne de défense en Community ; stockage WORM externe possible en Cloud.
Les tests prouvent le refus de TRUNCATE/DROP/ALTER au compte applicatif et la détection d'une troncature ;
`bin/ci` (`seuil:smoke`) vérifie en development que le compte applicatif n'a pas de droit DDL. La purge de rétention (RGPD-02) ne touche pas le journal : les données
personnelles y sont dans before/after chiffrés, dont la clé peut être tournée (haché sur le clair).

## Alternatives écartées
Gem `audited`/`paper_trail` (modifiables) ; table externe (WORM) — possible en Cloud plus tard.
