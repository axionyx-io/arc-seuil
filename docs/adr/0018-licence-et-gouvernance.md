# ADR-0018 — Licence AGPL-3.0 et gouvernance du dépôt

Statut : accepted (validée par Axionyx le 22/10/2026) · Date : 2026-10-22 · Exigences : CDC §3.1, §10.3, Q8

## Contexte
Axionyx doit arrêter la licence Community (AGPL-3.0 recommandée) et le nom définitif ; le dépôt public doit
contenir LICENSE, README FR/EN, CONTRIBUTING, SECURITY.md, code de conduite et changelog, sans secret ni client.

## Décision
- `LICENSE` = **AGPL-3.0** (texte officiel). Justification : oblige un concurrent qui héberge Arc Seuil en SaaS à
  publier ses modifications, protège l'offre Cloud. **Validée par Axionyx le 22/10/2026** (« AGPL ok ») ; tout changement de licence
  passe par une nouvelle ADR.
- Identifiant technique `seuil` partout ; la marque affichée (« Arc Seuil », ADR-0021) vient de `config/seuil.yml` (`SEUIL_BRAND`).
- Dépôt : README (FR/EN), CONTRIBUTING (une PR par exigence, CI verte, relecture humaine), SECURITY.md,
  CODE_OF_CONDUCT (Contributor Covenant 2.1), CHANGELOG (Keep a Changelog, SemVer), `.env` jamais versionné,
  exemples Acme SA / Globex SA, CDC et briefs internes hors dépôt (`.gitignore`).
- Le cœur ne dépend jamais du code Cloud (moteur séparé, ADR-0020).

## Conséquences
Le dépôt est publiable tel quel sous AGPL-3.0. La création d'un dépôt GitHub public est **reportée par décision
d'Axionyx du 22/10/2026** (« pas de GitHub public pour l'instant ») : le dépôt reste local jusqu'à un GO explicite ;
le workflow `.github/workflows/ci.yml` reste prêt et inerte.

## Alternatives écartées
MIT (diffusion maximale, mais aucune protection de l'offre Cloud) ; licence propriétaire (contraire à l'objectif).
