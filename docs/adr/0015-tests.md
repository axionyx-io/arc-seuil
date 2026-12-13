# ADR-0015 — Stratégie de tests et couverture

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §5 (tests par exigence), §7.6 (≥ 85 %), SECU-04

## Contexte
Chaque exigence est livrée avec ses tests ; la couverture du code métier doit rester ≥ 85 % ; l'isolation des
entités doit être prouvée, pas affirmée.

## Décision
- RSpec (modèles, services, politiques, requêtes, système), FactoryBot, shoulda-matchers, WebMock (aucun réseau
  sortant), Capybara + Playwright (Chromium des images `dev` et `test`) pour les parcours kiosque et back-office, Vitest
  pour les composants Vue.
- SimpleCov bloquant à 85 % (lignes) sur `app/` et `lib/seuil`, rapport Cobertura pour la CI.
- `spec/isolation` : structure (toute table avec `tenant_id` scopée), portée, écritures croisées, absence
  d'entité, jobs, routes (registre `routes.yml` : une route non déclarée fait échouer), méta-tests prouvant que
  les vérifications détectent une fuite, rapport `tmp/isolation_report.md`.
- Request specs : connexion par le vrai parcours (annuaire factice) ; compteurs Rack::Attack remis à zéro.
- Contrats partagés pour les adaptateurs ; contrat LDAP contre OpenLDAP en CI.
- Suite stable : vérifiée sur plusieurs graines avant chaque commit d'étape.

## Conséquences
Temps de suite ≈ 15 s (hors système ≈ 12 s) ; une PR de lot 1-4 ajoute ses specs et, pour toute nouvelle table,
un constructeur dans `IsolationDataset`.

## Alternatives écartées
Minitest (RSpec imposé par le CDC) ; Selenium (Playwright imposé).
