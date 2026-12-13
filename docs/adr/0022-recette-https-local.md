# ADR-0022 — Recette sur appareil réel : HTTPS local (profil compose `tls`)

Statut : proposed (lot 1, branche 21 ; à accepter par Axionyx) · Date : 2026-10-23 · Exigences : CDC §11.1
(« parcours complet sur iPad »), KIO-03, KIO-15, PERF-02 ; plan du lot 1 §2.3 et L1-5

## Contexte
La caméra (`getUserMedia`, lecture du QR, KIO-03) et le service worker (repli hors ligne KIO-15, cache PERF-02)
n'existent que dans un contexte sécurisé : HTTPS, ou `localhost`. Les tests automatiques tournent sur `localhost`
(Chromium dans le conteneur) ; un iPad du réseau local qui ouvre `http://192.168.x.y:3400` n'a ni caméra ni service
worker. La recette du lot 1 exige pourtant une démonstration sur iPad réel.

## Décision
- Un profil compose **`tls`**, désactivé par défaut, avec deux services :
  - `caddy` (image `caddy:2.8.4` épinglée) : termine TLS avec son **autorité interne** (`tls internal`) pour
    `SEUIL_TLS_HOST` et `localhost`, port hôte `3443`, administration désactivée, données dans le volume `seuil_caddy` ;
  - `recette-web` : Rails en development, ressources Vite **construites** (`VITE_RUBY_MODE=production`), sans serveur
    Vite : la page n'appelle que sa propre origine, le service worker et son cache fonctionnent comme en production.
- Le certificat racine est installé à la main sur l'iPad de recette (procédure dans `docs/installation.md`).
- Un contrôle de recette vérifie la pile dans un navigateur : contexte sécurisé, service worker actif et
  contrôlant la page, API caméra présente, page de repli servie hors ligne.

## Conséquences
- Aucune incidence sur la production : le profil ne s'active qu'à la demande ; en production, le reverse proxy de
  l'exploitant et sa PKI s'appliquent (`SEUIL_ASSUME_SSL=true`).
- Une dépendance d'image de plus (Caddy), limitée à la recette.
- L'autorité locale n'est approuvée que par les appareils où elle est installée ; la supprimer de l'iPad après la
  recette (Réglages → Général → VPN et gestion de l'appareil).
- Alternatives écartées : certificat auto-signé sans autorité (Safari ne laisse pas activer le service worker),
  tunnel public (expose la pile de développement hors du réseau local), `mkcert` (outil à installer sur l'hôte,
  contraire à ADR-0002).
