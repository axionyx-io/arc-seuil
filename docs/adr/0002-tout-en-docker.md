# ADR-0002 — Tout en Docker, aucun Ruby sur l'hôte

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §3 (installation `docker compose up`), §10.1 point 1

## Contexte
L'édition Community doit s'installer « en suivant le seul README » sur l'infrastructure Docker du client.
La machine de développement d'Axionyx n'a ni Ruby ni Node.

## Décision
- `Dockerfile` multi-étapes : `base` (Ruby + Node + bibliothèques natives), `browser` (Chromium + Playwright), `dev` et `test` qui en héritent (Chromium pour
  Playwright), `prod` (gabarit Kamal, non exercé au lot 0).
- `compose.yaml` (projet `seuil`) : web (3400, Vite 3401), jobs, mysql, mailpit, openldap, samba-ad, ci ;
  profils `dev`, `ldap`, `recette`, `ci`, `expose-db`.
- Les conteneurs applicatifs tournent avec l'uid/gid de la personne (`UID`/`GID`), gems et `node_modules` dans
  des volumes nommés : rien n'est écrit en root dans le dépôt.
- `bin/setup` (bash) fait tout depuis l'hôte : préflight (Docker, ports, disque), `.env` avec secrets aléatoires,
  images, dépendances, bases, seeds, contrôle de fumée `/up`. Le même script, appelé dans un conteneur
  (`SEUIL_IN_CONTAINER=1`), n'exécute que la partie applicative (utilisé par `bin/ci`).
- `bin/dev` démarre la pile ; `bin/dc` exécute une commande dans le conteneur web.
- Ports publiés choisis libres : 3400/3401/3406/3425/3426/3890/6360/3891/6361, modifiables dans `.env`.
- MySQL du compose sans journal binaire (`skip-log-bin`) : sinon la création des triggers (ADR-0006) exige SUPER.

## Conséquences
Un clone neuf + `bin/setup` + `bin/dev` suffit (vérifié). Les tests système tournent dans les images `dev` et `test` (même étape `browser`), donc aussi via `docker compose run web bin/rspec`.
Hors Docker (Ruby local), les scripts Rails classiques restent utilisables.

## Alternatives écartées
Devcontainer VS Code (dépend de l'éditeur) ; installation Ruby locale (hors contrainte).
