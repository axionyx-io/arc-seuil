# ADR-0005 — Chiffrement des champs et des fichiers

Statut : proposed · Date : 2026-10-22 · Exigences : SECU-01, CDC §9, RGPD

## Contexte
Nom, photo, signature, documents et autres données personnelles doivent être chiffrés au repos ; la recherche
par nom doit rester possible.

## Décision
- Chiffrement Active Record (`encrypts`) sur les champs personnels : visiteurs (prénom, nom, entreprise, e-mail,
  téléphone, champs personnalisés), liste de surveillance, motif de visite, données du passage, destinataire des
  notifications, mot de passe Wi-Fi, secrets TOTP, téléphone des collaborateurs, before/after de l'audit.
  `support_unencrypted_data = false` dès le départ.
- Recherche par nom : `name_normalized` (translittéré, minuscule, sans ponctuation) chiffré de façon
  **déterministe** → égalité stricte en SQL (SEC-02 « stricte ») ; la recherche approchante (faute de frappe,
  Jaro-Winkler ≥ 0,92) se fait en mémoire sur des ensembles petits par construction (visiteurs attendus du
  jour, liste de surveillance d'une entité).
- Clés : trois clés indépendantes en variables d'environnement (`.env` généré par `bin/setup`), jamais dans le
  dépôt ni dans `credentials`.
- Fichiers : service Active Storage `EncryptedDisk` (AES-256-GCM, IV par fichier, étiquette d'authenticité,
  clé dérivée de `SEUIL_FILE_ENCRYPTION_KEY`), téléversement direct désactivé. Édition Cloud : S3 compatible
  avec chiffrement côté serveur (lot 4).
- Les e-mails des collaborateurs (`users.email`) restent en clair : indexés, nécessaires aux envois, données
  professionnelles d'annuaire.

## Conséquences
Les specs vérifient en SQL brut que rien n'est lisible. Un `LIKE` sur un nom est impossible : les écrans de
recherche s'appuient sur des listes bornées (jour, entité).

## Alternatives écartées
Chiffrement du disque seulement (ne protège pas un dump) ; champs en clair + chiffrement de la base (idem).
