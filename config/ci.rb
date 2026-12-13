# Intégration continue d'Arc Seuil — source unique (ADR-0016).
# Exécutée par `bin/ci` dans le conteneur `ci` (image test) et, à l'identique, par GitHub Actions.
# Chaque étape doit être verte ; la couverture minimale est imposée par SimpleCov (spec/spec_helper.rb).

CI.run do
  # Garde : la CI ne modifie jamais db/structure.sql (empreinte prise avant toute migration, vérifiée après les bases et
  # en fin de CI) ; un dump réécrit en silence avait cassé les triggers d'ajout seul (14/11).
  step "Schéma : empreinte de db/structure.sql avant la CI", "bin/structure-guard", "record"
  step "Schéma : chaque migration de db/migrate reportée dans db/structure.sql", "bin/structure-guard", "versions"
  step "Setup", "bin/setup", "--skip-server"
  # L'application démarre aussi en development (Solid Cache/Queue/Cable sur leurs bases, Rails.cache,
  # POST /app/session sans 500) : ce que la suite de tests, en cache mémoire, ne peut pas voir.
  step "Bases de development (compte de migration)", "env", "RAILS_ENV=development", "bin/rails", "db:prepare"
  step "Fumée : environnement development (compte applicatif : Solid Cache/Queue/Cable, POST /app/session, TRUNCATE refusé)",
       "env", "RAILS_ENV=development", "bin/rails", "seuil:smoke"
  step "Schéma : db/structure.sql inchangé par les bases de development", "bin/structure-guard", "check"

  step "Style : RuboCop (rubocop-rails-omakase + rspec + cops Seuil)", "bin/rubocop"
  step "Style : ESLint", "npm", "run", "lint"
  step "Style : Prettier", "npm", "run", "format"
  step "Types : vue-tsc", "npm", "run", "typecheck"

  step "Sécurité : audit des gems", "bin/bundler-audit"
  step "Sécurité : audit npm", "npm", "audit", "--audit-level=moderate" # 0 avis toléré, outils de développement compris (17/11)
  step "Sécurité : Brakeman", "bin/brakeman", "--quiet", "--no-pager", "--exit-on-warn", "--exit-on-error"

  step "i18n : clés manquantes ou inutilisées (fr/de/en)", "bin/i18n-tasks", "health"

  # La suite principale relève chaque événement d'audit écrit par le code (spec/support/audit_value_collector.rb, dossier
  # vidé d'abord) ; l'étape suivante juge ce relevé COMPLET. Jamais à after(:suite) : un `bin/rspec <fichier>` partiel ne
  # relève rien et n'échoue donc jamais pour une valeur qu'il n'a pas vue (ADM-10, contrôle d'Axionyx du 28/11, 19h48).
  step "Tests : RSpec (modèles, requêtes, isolation des entités, système)",
       "sh", "-c", "rm -rf tmp/audit_values && SEUIL_AUDIT_VALUES_DIR=tmp/audit_values bin/rspec"
  step "Journal : chaque valeur, champ et acteur écrits par la suite nommés en FR, DE et EN (écran et export, ADM-10)",
       "bin/audit-values-check", "tmp/audit_values"
  # La démonstration se teste autour de minuit : specs de spec/time_sensitive.txt
  # rejouées avec l'horloge globale de la suite posée à 23:55 puis 00:05, heure de Zurich (nuit future, sans changement
  # d'heure ; serveur ET navigateur).
  step "Tests : passe ciblée à 23:55 puis 00:05 (heure de Zurich)", "bin/time-sensitive-pass"
  step "Tests : concurrence (SECU-06), charge mixte et volume réduits (PERF-01 à 05), hors transaction",
       # Un processus par fichier : la spec de charge laisse ses entités (journal en ajout seul) ; chaque processus repart
       # d'une base vide (spec/support/clean_database.rb).
       # Latences : garde-fous larges (machine partagée, 20 s) ; les seuils du CDC (API 500 ms, écran 300 ms, premier
       # affichage 2 s, « Sur site » 5 s) sont tenus par la recette de 600 s. Écritures de
       # 5 rôles : temps HORS SQL, 1 s au 95e centile ici (500 ms en recette).
       "env", "SEUIL_PERF=1", "SEUIL_PERF_VISITS=3000", "SEUIL_PERF_SECONDS=20", "SEUIL_PERF_P95_MS=1500", "SEUIL_PERF_SCREEN_MS=1500",
       "SEUIL_PERF_PAINT_MS=5000", "SEUIL_PERF_PRESENCE_MS=10000", "SEUIL_PERF_WRITES_P95_MS=1000", "RAILS_MAX_THREADS=10", "SEUIL_MIN_COVERAGE=0",
       "sh", "-c", "for f in $(find spec/perf -name '*_spec.rb' | sort); do bin/rspec \"$f\" || exit 1; done"
  step "Tests : Vitest (composants Vue)", "npm", "run", "test:coverage"

  step "Performance : budget du bundle kiosque (≤ 250 Ko gzip, PERF-02)", "bin/rails", "seuil:assets:budget"
  step "Schéma : diagramme entité-relation à jour", "bin/rails", "seuil:erd:check"
  step "API : description OpenAPI à jour", "bin/rails", "seuil:openapi:check"
  step "Schéma : db/structure.sql inchangé par la CI", "bin/structure-guard", "check"
end
