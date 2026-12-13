# ADR-0010 — Jeton d'appareil du kiosque

Statut : proposed · Date : 2026-10-22 · Exigences : ADM-11, SECU-05, KIO-15

## Contexte
La tablette doit être enregistrée par un code à usage unique, révocable, visible (en ligne / dernière activité), et
ne jamais pouvoir atteindre le back-office.

## Décision
- Un administrateur génère un **code d'activation** (8 caractères sans ambiguïté, 15 min, empreinte SHA-256 en base,
  montré une fois, journalisé).
- La tablette l'échange contre un **jeton d'appareil** (32 octets aléatoires) posé dans un cookie signé
  HttpOnly/Secure/SameSite=Strict limité au chemin `/kiosk` ; seule l'**empreinte** est stockée
  (`kiosks.device_token_digest`). Le CDC dit « chiffré » : l'empreinte est plus forte (irréversible) et répond au
  même besoin ; à confirmer par Axionyx.
- Battement toutes les 30 s (`POST /kiosk/heartbeat`) → `last_seen_at`, statut en ligne (fenêtre 2 min).
- Révocation : empreinte effacée → 401, écran « Adressez-vous à l'accueil » ; réactivation par nouveau code.
- Aucune donnée visiteur sur la tablette ; le PWA (manifeste `/manifest.json`, `scope: /kiosk`) ; service worker
  et mode dégradé réseau au lot 1.

## Conséquences
Un cookie volé ne sert qu'au chemin `/kiosk` et peut être révoqué ; l'activation est limitée (10/min par IP).

## Alternatives écartées
Jeton dans `localStorage` (lisible par un script) ; certificat client (lourd pour iPad en Accès guidé).
