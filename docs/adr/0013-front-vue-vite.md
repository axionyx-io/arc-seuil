# ADR-0013 — Front Vue 3 + TypeScript via vite_rails

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §8.1, §8.3, §7.5

## Contexte
Kiosque PWA sur iPad, back-office responsive et pages visiteur, en Vue 3 (Composition API, TypeScript), Vite,
Pinia, Vue Router, vue-i18n.

## Décision
- `app/frontend/` : `entrypoints/` (une entrée par espace), `lib/` (contexte, i18n, client API), `locales/`
  (JSON fr/de/en), un dossier par application (`kiosk/`, `app/`, `visit/`) avec `stores/`, `views/`, `components/`.
- Vite 8 via vite_rails : en développement, serveur lié à 0.0.0.0 dans le conteneur, balises vers
  `localhost:3401` (`VITE_RUBY_HOST` par processus dans `Procfile.dev`) ; en test/production, build par vite_ruby.
- État : Pinia ; appels JSON même origine avec CSRF (`lib/api.ts`) ; les pages de connexion restent rendues
  côté serveur (sans JavaScript, CSP stricte).
- Qualité : TypeScript strict, ESLint 9 (flat) + eslint-plugin-vue + Prettier, Vitest + @vue/test-utils.
- Accessibilité tactile : cibles ≥ 44 px, 18 px au kiosque, contraste AA, couleur d'entité par variable CSS.

## Conséquences
Les lots 1-4 ajoutent des vues et des stores sans changer la structure ; chaque composant a son test Vitest.

## Alternatives écartées
Hotwire/Turbo (hors CDC) ; Nuxt (client lourd inutile, SSR non requis).
