# ADR-0008 — Autorisation : permissions fines, rôles, Pundit

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §4, §4.1, ADM-09

## Contexte
Quatre rôles métier (admin, réception, sécurité, hôte), attribués par entité, avec une matrice de droits précise
et des rôles personnalisés en v1.x.

## Décision
- 18 permissions fines (`Seuil::Permissions`, ex. `visits.read_all`, `watchlist.manage`, `registry.read_site`).
- Rôles intégrés (`roles.tenant_id NULL`) = ensembles de permissions figés dans le code et installés par
  `install_built_in_roles!` ; rôles personnalisés = lignes avec `tenant_id` (ADM-09, lot 4).
- `AuthContext(user, tenant)` = union des permissions de ses rôles dans l'entité ; c'est le sujet des politiques.
- Pundit : `ApplicationPolicy` refuse tout par défaut ; chaque politique ouvre ses actions par permission et
  fournit une `Scope` ; `verify_authorized` systématique dans `/app`.
- La matrice §4.1 est testée ligne par ligne pour les quatre rôles (`spec/policies/matrix_spec.rb`).
- Relecture humaine obligatoire pour toute PR touchant rôles, politiques, isolation (CDC §10.2).

## Conséquences
Ajouter une fonctionnalité = ajouter une permission, l'attribuer aux rôles intégrés, écrire la politique et sa
ligne de matrice. Super-admin Cloud (sans accès aux données visiteurs) = module Cloud, lot 4.

## Alternatives écartées
CanCanCan (DSL centralisée moins lisible par ressource) ; rôles codés en dur dans les contrôleurs.
