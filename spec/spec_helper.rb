# frozen_string_literal: true

# Couverture de tests (CDC §7.6 : ≥ 85 % du code métier), mesurée sur toute la suite RSpec.
# Le seuil est bloquant : la CI échoue en dessous (ADR-0015).
require "simplecov"
require "simplecov-cobertura"

# En simulation (rswag:specs:swaggerize lance RSpec avec --dry-run), aucune ligne n'est exécutée :
# la couverture n'a pas de sens et ne doit pas faire échouer la génération de l'OpenAPI.
# Étape :perf de bin/ci (processus séparé) : pas de couverture, pour ne pas écraser celle de la suite principale.
SimpleCov.start "rails" unless ARGV.include?("--dry-run") || ENV["SEUIL_PERF"]
SimpleCov.configure do
  enable_coverage :branch
  minimum_coverage ENV.fetch("SEUIL_MIN_COVERAGE", 85).to_i
  skip "/spec/"
  skip "/config/"
  skip "/db/"
  skip "/lib/tasks/"
  skip "/lib/rubocop/"
  group "Adaptateurs", "app/adapters"
  group "Politiques", "app/policies"
  group "Services", "app/services"
  formatter SimpleCov::Formatter::MultiFormatter.new([
    SimpleCov::Formatter::HTMLFormatter,
    SimpleCov::Formatter::CoberturaFormatter
  ])
end

RSpec.configure do |config|
  # Lot du 11/12, item 5 : toute dépréciation de RSpec (« implicit block expectation »…) fait ÉCHOUER l'exemple, au lieu
  # d'un paragraphe en fin de sortie que personne ne lit (gateway_spec passait une lambda à expect(…)).
  config.raise_errors_for_deprecations!
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.shared_context_metadata_behavior = :apply_to_host_groups
  config.filter_run_when_matching :focus
  # Specs hors transaction (concurrence, charge, volume : SECU-06, PERF-01, 03, 05) : seulement dans l'étape dédiée de
  # bin/ci (SEUIL_PERF=1), processus séparé, car elles laissent en base des lignes que le journal d'audit interdit
  # d'effacer.
  config.filter_run_excluding :perf unless ENV["SEUIL_PERF"]
  # Captures de l'interface (avant/après d'un changement visuel) : à la demande seulement (SEUIL_CAPTURES=avant|apres).
  config.filter_run_excluding :ui_captures unless ENV["SEUIL_CAPTURES"]
  # Preuve « ajout d'une langue par simple fichier » (KIO-02) : ne tourne que dans un arbre jetable où it.yml et it.json
  # existent (SEUIL_LANGUE_AJOUTEE=1).
  config.filter_run_excluding :langue_ajoutee unless ENV["SEUIL_LANGUE_AJOUTEE"]
  config.example_status_persistence_file_path = "spec/examples.txt"
  config.disable_monkey_patching!
  config.default_formatter = "doc" if config.files_to_run.one?
  config.order = :random
  Kernel.srand config.seed
end
