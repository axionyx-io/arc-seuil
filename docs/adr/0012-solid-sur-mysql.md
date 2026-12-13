# ADR-0012 — Solid Queue / Cache / Cable sur MySQL, jobs porteurs de l'entité

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §8.1, DISP-06, SECU-04

## Contexte
Le CDC veut files, cache et temps réel sur MySQL, sans Redis, pour simplifier l'installation Community.

## Décision
- Quatre schémas par environnement (`seuil_<env>`, `_cache`, `_queue`, `_cable`), schémas dumpés en SQL
  (`db/*_structure.sql`) ; Solid Cache comme `cache_store`, Solid Queue comme `queue_adapter` (worker `bin/jobs`,
  service `jobs` du compose), Solid Cable pour Action Cable (vue des présents, appel nominal).
- `ApplicationJob` : l'entité courante est sérialisée et restaurée par acts_as_tenant ; la mise en file **sans**
  entité est refusée (`TenantRequired`), sauf `tenant_optional!` pour la maintenance globale.
- Les compteurs Rack::Attack vivent dans Rails.cache (mémoire en test).

`config/cache.yml` déclare `database: cache` pour chaque environnement (sinon Solid Cache vise la base primaire) ;
`bin/ci` le contrôle par `seuil:smoke` en development.

## Conséquences
Un seul serveur à exploiter (MySQL) ; supervision des files par les tables Solid Queue (lot 3). Les tests
d'isolation prouvent qu'un job retrouve son entité.

## Alternatives écartées
Redis + Sidekiq (un service de plus, contraire au CDC).
