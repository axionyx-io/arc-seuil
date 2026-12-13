# Contribuer à Arc Seuil

Merci de votre intérêt. Arc Seuil est développé par Axionyx avec une assistance IA (règles du projet : `docs/developpement.md`) ; les contributions externes sont les bienvenues selon les règles ci-dessous.

## Règles de base

- Une branche et une pull request par exigence ou petit groupe d'exigences, référençant les identifiants du cahier des charges (ex. `KIO-05`).
- Les tests sont écrits avec le code ; une PR n'est fusionnée que si l'intégration continue est verte (`bin/ci`).
- Relecture humaine obligatoire pour toute PR touchant l'authentification, les rôles, l'isolation des entités, le chiffrement ou la liste de surveillance.
- Les décisions d'architecture (`docs/adr/`) ne sont pas remises en cause sans accord d'Axionyx ; ouvrez une issue d'abord.
- Code et identifiants en anglais, interface traduite (FR, DE, EN), documentation en français.
- Aucun secret, aucune donnée réelle, aucune adresse interne, aucun client nommé : les exemples utilisent Acme SA et Globex SA.

## Démarrer

```bash
bin/setup
bin/dev
docker compose --profile ci run --rm ci
```

## Style

RuboCop (`rubocop-rails-omakase`), ESLint et Prettier sont appliqués par la CI. Lancez `bin/dc bin/rubocop -a` et `bin/dc npm run lint:fix` avant de proposer une PR.
