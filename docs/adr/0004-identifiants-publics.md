# ADR-0004 — Identifiants publics UUID v7

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §9 (règles de modélisation)

## Contexte
« Les identifiants exposés dans les URL sont des UUID ou des jetons signés, jamais des identifiants séquentiels. »

## Décision
- Clé primaire interne `id BIGINT` (jointures, Solid*, performances InnoDB).
- Colonne `public_id CHAR(36)` UUID **v7** (`SecureRandom.uuid_v7`, triable par temps), unique, figée, exposée
  par `to_param`, `find_by_public_id!` (concern `HasPublicId`) sur tout modèle adressé par URL ou API.
- Les objets uniquement internes (lignes de jointure, badges…) n'ont pas de `public_id`.
- Les ressources non adressables par identifiant utilisent un jeton signé (ADR-0019).

## Conséquences
Aucune énumération possible ; un identifiant Globex sous Acme donne 404 (ADR-0003). Un `public_id` ne change
jamais (ReadonlyAttributeError).

## Alternatives écartées
UUID v4 en clé primaire (index aléatoire coûteux sur InnoDB) ; `binary(16)` (moins lisible pour le support).
