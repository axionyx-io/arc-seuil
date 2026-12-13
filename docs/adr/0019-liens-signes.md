# ADR-0019 — Liens signés /visit/:token

Statut : proposed · Date : 2026-10-22 · Exigences : SECU-09, VIS-05, VIS-13, VIS-08

## Contexte
Les liens envoyés par e-mail (signature à l'avance, questionnaire, annulation) doivent être signés, à usage
limité, avec date d'expiration.

## Décision
- `VisitLink` : ligne par lien (entité, visite, visiteur, objet, `uses_left`, `expires_at`, `revoked_at`) et
  **empreinte** du jeton brut ; le jeton transmis est le brut **signé** par `Rails.application.message_verifier
  (:visit_link)` avec objet et expiration.
- `VisitLink.redeem(token)` : vérifie la signature, retrouve la ligne par empreinte (sans entité, via
  `CrossTenant::Authentication`), refuse si expiré, révoqué ou épuisé ; `consume!` décrémente sous verrou.
- `Guest::BaseController` pose l'entité depuis le lien et sert un contexte minimal (NOT-04) ; lien invalide → 410.
- Limite 60 requêtes / min par IP sur `/visit`.

## Conséquences
Un lien ne révèle rien par lui-même, ne peut être forgé, et peut être révoqué (modification de visite, VIS-08).

## Alternatives écartées
`generates_token_for` seul (pas de révocation ni de compteur d'usage) ; jeton en clair en base.
