# ADR-0003 — Multi-entités par colonne tenant_id + acts_as_tenant

Statut : proposed · Date : 2026-10-22 · Exigences : ADM-01, ADM-02, SECU-04, CDC §8.1, §9

## Contexte
Plusieurs entités (sociétés d'un groupe, locataires, clients Cloud) partagent une instance ; un site peut être
partagé par plusieurs entités ; aucune donnée ne doit fuir d'une entité à l'autre, et cela doit être prouvé.

## Décision
- Chaque table métier porte `tenant_id` ; le concern `TenantScoped` applique `acts_as_tenant :tenant`
  (belongs_to optional + présence exigée, `tenant_id` figé après création).
- `ActsAsTenant.require_tenant = true` : toute requête scopée hors contexte lève `NoTenantSet`.
- Tables globales (sans portée) : `tenants`, `sites`, `kiosks`, `users` (sans `tenant_id`) ; `roles`, `sessions`,
  `site_tenants`, `audit_anchors` portent `tenant_id` sans être scopées (liste blanche justifiée dans
  `spec/isolation/structure_spec.rb`, lues avant que l'entité soit connue ou toutes chaînes confondues).
  Elles ne portent aucune donnée visiteur.
- Les lectures inter-entités voulues passent par des modules nommés, seuls autorisés à lever la portée
  (cop RuboCop `Seuil/NoWithoutTenant`, liste blanche de chemins) :
  `CrossTenant::Authentication` (jeton d'API, lien visiteur, entités d'un utilisateur),
  `CrossTenant::Membership` (synchronisation des rôles), `CrossTenant::AuditTrail` (chaîne globale),
  `CrossTenant::SiteRegistry` (registre d'un site partagé, REC-01, journalisé), `KioskApp::SiteScope`.
- Les jobs transportent l'entité (acts_as_tenant) et refusent la mise en file sans entité (ADR-0012).
- Preuve : `spec/isolation` (structure, portée, écritures croisées, absence d'entité, routes, méta-test).

## Conséquences
Oubli impossible en silence : une table ajoutée sans portée, une route non déclarée ou un `without_tenant`
hors liste font échouer la CI. Coût : les tests créent toujours leurs données sous une entité.

## Alternatives écartées
Un schéma MySQL par entité (migrations × N, site partagé pénible) ; Row-Level Security (absente de MySQL).
