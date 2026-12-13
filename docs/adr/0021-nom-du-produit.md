# ADR-0021 — Nom du produit « Arc Seuil » et identifiants techniques `seuil`

Statut : accepted (nom tranché par Axionyx le 22/10/2026) · Date : 2026-10-22 · Exigences : CDC §12.2 Q8, §10.3

## Contexte
Le CDC laissait le nom définitif ouvert (Q8). Axionyx a tranché le 22/10/2026 : le produit s'appelle
**Arc Seuil**. Le lot 0 avait été construit sous le nom de travail « Seuil », présent à
la fois dans les noms affichés (interface, PWA, API, documentation) et dans les identifiants techniques
(module Ruby `Seuil`, gem/namespace `seuil`, bases `seuil_*`, projet compose `seuil`, conteneurs `seuil-*`,
variables `SEUIL_*`, cop `Seuil/NoWithoutTenant`, en-tête `X-Seuil-Signature`, groupes d'annuaire `Seuil-*`).

## Décision
- **Nom affiché et documentaire : « Arc Seuil »**, partout où un humain le lit : clé i18n `seuil.product_name`
  (FR/DE/EN), titres des pages et du manifeste PWA, émetteur TOTP, titre OpenAPI, README, guide de développement, ADR, recette,
  en-têtes de fichiers. La marque reste surchargeable par entité via `SEUIL_BRAND` / `config/seuil.yml:brand`
  (édition Cloud), valeur par défaut « Arc Seuil ».
- **Identifiants techniques inchangés : `seuil`** (module Ruby, bases, conteneurs, variables d'environnement,
  cop RuboCop, en-tête HMAC, noms de groupes de l'annuaire de démonstration). Un identifiant court, sans espace ni
  majuscule, est plus sûr dans les noms de bases, d'images et de variables ; le renommer n'apporte rien à
  l'utilisateur et casserait les installations qui suivraient l'ADR-0002.
- Le nom de dépôt et l'organisation GitHub sont décidés par Axionyx à la création du dépôt public (ADR-0018).

## Conséquences
- Tout nouveau texte visible utilise `t("seuil.product_name")` ou `Seuil.config[:brand]`, jamais le littéral.
- La documentation écrit « Arc Seuil » ; les commandes et chemins gardent `seuil`.
- Les groupes d'annuaire `Seuil-Admins`… restent des exemples de démonstration : une entité réelle mappe ses propres
  groupes via `GroupRoleMapping`.

## Alternatives écartées
- Renommer aussi les identifiants techniques (`ArcSeuil`, `arc_seuil_*`) : coût de migration (bases, volumes,
  images, variables) sans bénéfice utilisateur ; possible plus tard par une ADR dédiée si Axionyx le souhaite.
