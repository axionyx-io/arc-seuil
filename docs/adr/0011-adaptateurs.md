# ADR-0011 — Adaptateurs d'intégration

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §6, §8, INT-01 à INT-06, INT-12

## Contexte
Six intégrations obligatoires en v1.0, chacune remplaçable par un client Community sans toucher au cœur ; les
systèmes réels (Exos, Wi-Fi, imprimante, intranet, SMS) ne sont pas connus au lot 0 (Q1-Q4, Q6).

## Décision
- Sept domaines sous `app/adapters/seuil/adapters/<domaine>/` : annuaire, contrôle d'accès, Wi-Fi, impression,
  SMS, messagerie, intranet. Chacun expose une classe `Base` (méthodes abstraites, erreurs `Error`/`Unavailable`,
  objets de valeur `Data.define`), une implémentation `Fake` (mémoire, panne simulable quand utile) et, si
  possible, une implémentation réelle minimale (`Ldap`, `Browser`, `Smtp`, `Webhook`).
- Registre `Seuil::Adapters.for(:domaine)` : choix par `config/seuil.yml` (variables `SEUIL_*_ADAPTER`),
  surcharge par entité possible (Cloud).
- Un **contrat de test partagé** par domaine (`spec/support/shared_examples`) exécuté contre chaque
  implémentation ; le contrat annuaire tourne aussi contre OpenLDAP en CI.
- Les adaptateurs ne touchent pas Active Record et ne sont jamais appelés dans une requête visiteur : appels
  en jobs (file de reprise INT-02).

## Conséquences
Brancher Exos (lot 2) = une classe `AccessControl::Exos` qui passe le contrat. Les factices suffisent à faire
tourner et démontrer l'application sans aucun système externe.

## Alternatives écartées
Gems d'intégration propres à chaque fournisseur appelées directement depuis les modèles.
