# ADR-0026 — Sauvegardes chiffrées (age), signées, et restauration testée sur installation neuve

- Statut : proposed (24/10/2026, lot 3, Q-L3-13)
- Exigences : DISP-05 (sauvegarde quotidienne de MySQL et des fichiers, restauration testée chaque trimestre),
  critère de sortie du lot 3 « restauration de sauvegarde réussie »

## Contexte

Avant le lot 3, la seule consigne était « sauvegardez MySQL, `storage/` et `.env` » (`installation.md`). Une base
sans les clés de `.env` est illisible (ADR-0005) ; des clés sans la base ne servent à rien ; une sauvegarde jamais
restaurée n'est pas une sauvegarde. Arc Seuil Community doit rester installable sans service extérieur.

## Décision

1. **Outil** : trois scripts lisibles, sans dépendance hors Docker : `bin/backup`, `bin/restore`,
   `bin/restore-check`. Le vidage de la base se fait par le `mysqldump` du conteneur MySQL (même version que le
   serveur), avec le compte de migration (ADR-0006), en une seule photographie `--single-transaction` de la base
   principale et de la base des files. Les bases de cache et de WebSocket ne sont pas sauvegardées.
2. **Contenu** : vidage, `storage/` (pièces jointes déjà chiffrées, ADR-0005), `.env`, manifeste d'empreintes
   SHA-256.
3. **Chiffrement** : [age](https://age-encryption.org) vers une **clé publique** (`SEUIL_BACKUP_AGE_RECIPIENT`) ; la
   clé privée reste hors du serveur. Le serveur peut écrire des sauvegardes, il ne peut pas les relire : une
   compromission du serveur n'expose pas l'historique des sauvegardes copiées ailleurs. age est installé dans
   l'image (paquet Debian), aucun outil n'est requis sur l'hôte en dehors de Docker, `tar` et `sha256sum`/`shasum`.
4. **Signature** (G5 b13, M1) : age n'authentifie pas l'expéditeur et le manifeste voyage dans l'archive. Chaque
   archive est donc signée (`ssh-keygen -Y sign`, espace `seuil-backup`) par une clé du serveur
   (`SEUIL_BACKUP_SIGNING_KEY`, défaut `~/.config/seuil/backup_signing_key`, refusée dans le dépôt monté dans le
   conteneur `web`) ; `bin/restore` exige la clé publique de vérification
   (`--signer`), conservée hors du serveur avec la clé privée age, et refuse toute archive non signée, modifiée ou
   signée par une autre clé, et exige la date de l'archive (`--created-at`) contre la substitution d'une archive
   plus ancienne.
   **Import borné** (contre-G5 b13, N1) : le vidage ne contient que tables et données (`--skip-triggers`, sans
   routines ni événements) ; il est importé par un compte MySQL temporaire limité aux deux bases exactes, créé et
   supprimé pendant l'import ; les triggers d'ajout seul sont recréés depuis `db/structure.sql`, jamais depuis
   l'archive. Défenses en plus : liste blanche des formes mysqldump (`lib/seuil/dump_check.rb`), contenu du tar
   exactement attendu, `storage.tar` limité à `storage/` sans lien, valeurs des clés de forme fixe, `.env` jamais
   exécuté, `--skip-system-command`.
5. **Restauration** : `bin/restore` remplace les bases et `storage/`, reprend les **clés de données** de l'archive
   dans `.env` (les mots de passe et réglages de l'installation restent les siens), ne lance jamais `db:prepare`
   (qui exécute les seeds en créant une base) et termine par une vérification bloquante
   (`seuil:restore:verify` : chaînes d'audit, déchiffrement, sommes de contrôle des fichiers). Tout est contrôlé
   avant la première modification (`--check-only` pour le seul contrôle) ; une sauvegarde de sécurité de
   l'installation courante précède le remplacement des bases ; le nouveau `.env` est posé d'un coup.
6. **Restauration testée** : `bin/restore-check` restaure sur un projet compose neuf (volume MySQL vide, secrets
   régénérés), comme `bin/ci-fresh`, sans toucher l'installation courante ; mode démonstration autonome pour la
   recette.
7. **Rétention et copie hors site** : laissées à la politique du client (CDC DISP-05 « alignée sur la politique
   interne »), documentées dans `docs/exploitation.md`.
8. **Traçabilité** : `backup.created` et `backup.restored` dans la chaîne d'audit globale.

## Conséquences

- Perdre la clé privée age rend toutes les sauvegardes inutilisables, perdre la clé publique de signature empêche de
  les restaurer : la documentation exige de les conserver ensemble, en deux exemplaires, hors du serveur.
- Un attaquant maître du serveur (compte qui lance les sauvegardes) peut signer une archive forgée. La signature
  protège contre une archive déposée ou modifiée hors du serveur. Contre une faille de l'application, elle ne protège
  que si l'application ne peut pas écrire le code exécuté avec la clé (scripts, `lib/`, `.git`) : en production le
  dépôt est monté en lecture seule par tous les services (`compose.production.yaml` ; refus des scripts sinon, et si
  la configuration ne se lit pas) ; la pile de développement (`compose.yaml`, dépôt monté en écriture) n'offre pas
  cette garantie (avertissement). Les fichiers de travail sont hors du dépôt, les outils de repli tournent par
  `docker run` sans réseau, sans `.env` ni dépôt, et le verrou commun vit dans le dossier privé de l'utilisateur. Dans tous les cas, l'import borné limite une archive aux deux bases
  de l'installation et la vérification refuse tout trigger en trop, routine, événement ou vue.
- La liste blanche suit la sortie de mysqldump 8.4.11 (image épinglée) : une autre version peut faire refuser une
  archive légitime (échec fermé) ; le contrôle trimestriel (`bin/restore-check`) sert de sentinelle.
- Les scripts visent le service MySQL du compose (compte root du conteneur pour le compte d'import temporaire) ; un
  MySQL externe demande une procédure adaptée.
- La restauration exige le même nom de base que l'archive (`SEUIL_DATABASE_NAME`) : refus explicite sinon.
- Pas de sauvegarde incrémentale ni de journal binaire (nœud unique, `skip-log-bin`) : la perte maximale est d'une
  journée, cohérente avec « sauvegarde quotidienne ». Une politique plus fine (binlog, réplication) relève de
  l'édition Cloud (lot 4).
- Variante écartée : `openssl enc` avec phrase de passe (secret symétrique présent sur le serveur, pas
  d'authentification du chiffré).
