# ADR-0025 — Purge des tables en ajout seul (signatures, journal d'audit)

- Statut : **partie B1 acceptée** le 02/11/2026 (décision d'Axionyx, 17h07, transmise par écrit) et codée ;
  **partie B2 proposed**. Rédigée le 02/11/2026 (lot 3, question Q-L3-10 du plan ; prévue dès le plan du lot 3, citée
  par le code depuis le 24/10 sans avoir été écrite). Partie A : état codé et en vigueur dans la 1.0, modifié par B1.
  Partie B2 : suppression des lignes et purge du journal, NON codée, qui attend un accord écrit d'Axionyx
  (docs/developpement.md, règle 5).
- Exigences : RGPD-01 et RGPD-02 (durées de conservation, purge automatique), RGPD-04 (effacement), KIO-05 et VIS-05
  (preuve de signature), SECU-06 (journal d'audit intègre), ADM-12 (règles de conservation par entité)

## Contexte

Deux tables sont en **ajout seul**, garanties par la base elle-même (triggers `BEFORE UPDATE` et `BEFORE DELETE` qui
lèvent une erreur, `db/structure.sql`) et par le modèle :
- `signatures` (KIO-05) : preuve qu'un visiteur a signé une version donnée d'un règlement. Chaque ligne fige le
  visiteur, la version, l'empreinte du texte signé dans la langue affichée (`policy_sha256`) et l'empreinte de
  l'image (`image_sha256`). L'**image** de la signature manuscrite est une pièce jointe (Active Storage, chiffrée,
  ADR-0005), hors de la table ;
- `audit_events` (SECU-06) : journal à chaîne d'empreintes, ancré dans `audit_anchors`. Il ne contient pas de donnée
  personnelle (identifiants publics et comptes seulement).

Le compte MySQL de l'application n'a que les droits DML (ADR-0006) : il ne peut ni supprimer un trigger ni passer
outre. Une purge de ces tables demande donc une décision d'architecture, d'où cette ADR.

Les règles de conservation (ADM-12) existent pour les deux types : signatures 3 ans par défaut (bornes 1 à 10 ans),
journal d'audit 5 ans (bornes 1 à 10 ans), `RetentionRule::DEFAULTS` et `BOUNDS`.

## Partie A — État en vigueur dans la version 1.0 (codé, testé)

1. **Aucune purge des deux tables.** `RetentionPurge#run!` ne touche jamais `signatures` ni `audit_events` ; l'aperçu
   de la purge les annonce « kept » ; l'écran *Conservation des données* affiche leur durée, avec la mention
   « conservées (ajout seul, non purgées) » ; `docs/exploitation.md` et `docs/administration.md` le disent.
2. **Ce qui dépend d'une signature est anonymisé, non supprimé** (`RetentionPurge`, aussi utilisé par l'effacement
   RGPD-04, `DataSubject#erase!`) :
   - une visite ou un passage lié à une signature est gardé, mais ses réponses de formulaire, son motif et son titre
     sont effacés ; ses badges, accès Wi-Fi, marques d'appel, alertes, tâches, liens et envois sont supprimés ;
   - un visiteur lié à une signature est gardé sous forme anonyme : nom remplacé par « — », prénom, entreprise,
     e-mail, téléphone et champs libres effacés, rattachement au carnet d'un hôte retiré ;
   - tout ce qui n'est pas lié à une signature est supprimé.
3. **Conséquence** : la ligne de signature (visiteur anonymisé, version, empreinte du texte signé, date) reste
   conservée sans limite de durée, y compris après un effacement RGPD-04. Jusqu'au 02/11/2026, l'**image** de la
   signature manuscrite l'était aussi : la partie B1 l'efface désormais avec les données du visiteur. L'export
   RGPD-04 mentionne les signatures (type, version, date, canal) ; l'image n'est pas exportée.
4. **Journal d'audit** : conservé sans limite ; aucune donnée personnelle n'y entre (vérifié notamment par
   `spec/lib/seuil/json_log_formatter_spec.rb` pour les journaux de requête, et par les specs des actions sensibles,
   dont `spec/requests/app/admin/data_subjects_spec.rb` et `spec/requests/app/address_book_import_spec.rb`, pour les
   événements) ; sa chaîne reste vérifiable de bout en bout (`seuil:audit:verify`).

Cet état est une **limite connue de la 1.0**, inscrite dans la recette du lot 3 : les lignes de signature ne suivent
pas la durée affichée à l'écran, ce que la partie B2 trancherait.

## Partie B1 — Image de la signature effacée avec les données du visiteur (ACCEPTÉE, codée)

Décision d'Axionyx du 02/11/2026, 17h07, transmise par écrit (« je prends ta recommandation ») :
**l'image de la signature manuscrite est supprimée en même temps que les autres données du visiteur**, à la purge de
conservation (ADM-12, RGPD-01, RGPD-02) **et** à l'effacement RGPD-04. Seule reste la **preuve de signature, sans
donnée personnelle** : date, version du règlement, empreinte du document signé.

1. **Quand** : `RetentionPurge` efface les images
   - des signatures d'un passage anonymisé par la purge des visites (les réponses de ce passage sont effacées au même
     moment) ;
   - de toutes les signatures d'un visiteur anonymisé (purge des visiteurs sans visite récente, ou effacement RGPD-04
     par `DataSubject#erase!`, qui passe par la même méthode).
2. **Comment** : la pièce jointe (`active_storage_attachments`) est supprimée sans toucher la ligne de signature, et
   l'empreinte de l'image (`image_sha256`) est mise à NULL, dans la transaction de la purge ou de l'effacement ; après
   la validation, le blob est **purgé** (ligne `active_storage_blobs` et fichier chiffré du stockage), jamais
   seulement détaché. Comptes journalisés (`purge.executed`, `subject.erased`), jamais un nom.
3. **Ce qui reste** (la preuve) : `signed_at`, `expires_at`, `policy_id` et `policy_version`, `policy_sha256`
   (empreinte du texte signé dans la langue affichée), `locale`, `via`, et le lien vers le visiteur et le passage
   **anonymisés** (nom « — », aucun autre champ). Plus d'image, plus d'empreinte de l'image.
4. **Garde de la base** : le trigger `signatures_no_update` n'autorise plus qu'une seule écriture, passer
   `image_sha256` d'une valeur à NULL, toutes les autres colonnes inchangées (comparaison `<=>` colonne par colonne) ;
   toute autre modification reste refusée, `signatures_no_delete` est inchangé (aucune ligne n'est supprimée). Une
   spec vérifie que le trigger compare chaque colonne de la table (une colonne ajoutée sans mise à jour du trigger fait
   échouer la CI). La restauration (`seuil:restore:triggers`) recrée les triggers à corps composé (`BEGIN … END`) et la
   vérification compare leur texte à celui de `db/structure.sql`.
5. Le kiosque et le lien continuent de dispenser de signer tant que la signature est valide (`expires_at`) : la
   preuve suffit, l'image n'est pas relue.

Restent **proposés, non décidés** (partie B2 ci-dessous) : la suppression des lignes de signature au-delà
de la durée de l'entité, la purge par tranches du journal d'audit, le compte MySQL `purge`.

## Partie B2 — Mécanisme proposé (non codé, non décidé)

1. **Compte MySQL `purge` distinct** (`SEUIL_DATABASE_PURGE_USER`), utilisé seulement par `RetentionPurgeJob` pour ces
   deux tables, avec `DELETE` sur `signatures`, `audit_events`, `audit_anchors` et `active_storage_*`, sans autre
   droit d'écriture.
2. **Triggers conditionnels** à la place des triggers actuels : `BEFORE DELETE` n'autorise la suppression que si
   `CURRENT_USER()` est le compte `purge` **et** si la ligne est plus ancienne que la durée de conservation de son
   entité (lue dans `retention_rules`, avec la borne minimale codée en dur dans le trigger) ; `BEFORE UPDATE` reste
   un refus inconditionnel.
3. **Signatures** : suppression de la ligne et de son image (pièce jointe) au-delà de la durée de l'entité, puis du
   visiteur anonymisé devenu orphelin ; comptes journalisés (`purge.executed`), jamais un nom.
4. **Journal d'audit** : purge par **tranches entières** de la chaîne de l'entité (les plus anciennes), jamais un
   événement isolé ; l'ancre (`audit_anchors`) est déplacée sur le premier événement conservé, et un événement
   `audit.truncated` (empreinte de la tranche supprimée, bornes, nombre) est ajouté à la chaîne, pour que
   `seuil:audit:verify` distingue une purge autorisée d'une suppression frauduleuse.
5. ~~Effacement RGPD-04 de l'image~~ : décidé et codé par la partie B1.

Coût estimé : une migration (triggers), un compte MySQL de plus dans l'installation et les sauvegardes, la
vérification de chaîne étendue, et leurs specs ; relecture humaine obligatoire (données personnelles, triggers,
journal d'audit).

## Conséquences

- La partie A, modifiée par la partie B1, s'applique ; tant que la partie B2 n'est pas acceptée par écrit, la recette
  indique la conservation des lignes de signature et du journal comme limite.
- Partie B1 : branche `lot3/signature-image`, relecture de sécurité ; preuve
  `spec/services/signature_image_erasure_spec.rb` (purge et effacement, blob purgé, preuve gardée, trigger, contre-
  épreuves).
- Question encore ouverte pour Axionyx et le délégué à la protection des données (B2) : quelle durée minimale imposer
  à la preuve de signature (litige, assurance) avant de supprimer ses lignes ?
