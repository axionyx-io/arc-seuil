# ADR-0020 — API /api/v1 et points d'extension Cloud

Statut : proposed · Date : 2026-10-22 · Exigences : INT-08, CDC §3.2, §3.3, §8.2

## Contexte
API REST documentée (OpenAPI 3) avec jetons par entité ; modules Cloud dans un moteur Rails séparé branché sur
des points d'extension du cœur.

## Décision
- `Api::V1::BaseController` (API only) : jeton `Bearer` par entité (`api_tokens`, empreinte, portées `read`/`write`,
  expiration, révocation, dernier usage), 401/403/404 JSON, 300 req/min par jeton.
- Description OpenAPI 3 **générée depuis les request specs** (rswag) : `swagger/v1/openapi.yaml`, servie sur
  `/api-docs`, consultable sur `/api/docs` ; contrôle de fraîcheur en CI. Versionnage par préfixe `/api/v1`.
- Points d'extension pour `seuil-cloud` (dépôt privé, lot 4) : registre d'adaptateurs surchargeable par entité,
  `Seuil.config` (drapeaux de fonctionnalité à venir), politiques Pundit héritables, routes montables d'un
  moteur, `tenants.settings`. Le cœur n'importe jamais de code Cloud.
- Webhooks signés HMAC (INT-08) : patron déjà appliqué par l'adaptateur intranet.

## Conséquences
Toute route d'API nouvelle est documentée par son test ou la CI échoue ; les clients Community disposent d'une
API stable dès le lot 2.

## Alternatives écartées
GraphQL (hors CDC) ; documentation manuelle (dérive).
