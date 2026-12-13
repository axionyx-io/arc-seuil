# frozen_string_literal: true

# Passe Safari (WebKit de Playwright, GO d'Axionyx du 28/11 12h55) : la borne tourne sur Safari iPad. Les exemples
# marqués `:webkit` (spec/system/webkit) ne tournent que dans une image qui a WebKit EN PLUS de Chromium
# (docker/webkit.Dockerfile, lancée par bin/webkit-pass). Ailleurs (image de test normale, bin/ci), ils sont exclus,
# jamais en silence : la sortie de RSpec dit « WebKit absent : passe Safari NON exécutée » avec le nombre d'exemples
# sautés (spec/bin/webkit_pass_spec.rb le prouve). Demandée explicitement (SEUIL_WEBKIT=1) sans WebKit, la suite
# s'arrête en échec avant le premier exemple.
# Pas de Rails ici : la spec de la bannière charge ce fichier seul, dans un RSpec sans base.
module WebkitPass
  BANNER = "WebKit absent : passe Safari NON exécutée"

  module_function

  def browsers_path = ENV["PLAYWRIGHT_BROWSERS_PATH"].to_s

  # Un dossier webkit-<révision> installé jusqu'au bout par `playwright install webkit`.
  def available?(path = browsers_path)
    !path.empty? && Dir.glob(File.join(path, "webkit-*", "INSTALLATION_COMPLETE")).any?
  end

  def requested? = ENV["SEUIL_WEBKIT"] == "1"

  def banner(skipped)
    "#{BANNER} (#{skipped} exemple#{'s' if skipped > 1} :webkit sauté#{'s' if skipped > 1} ; " \
      "image avec WebKit : bin/webkit-pass, docs/developpement.md)"
  end

  def install!(config)
    return if available?

    if requested?
      warn "\n*** #{BANNER} : SEUIL_WEBKIT=1 demandé, mais aucun WebKit sous « #{browsers_path} ». Échec. ***\n"
      exit 1
    end
    config.filter_run_excluding :webkit
    config.after(:suite) do
      skipped = RSpec.world.all_examples.count { |example| example.metadata[:webkit] }
      next if skipped.zero?

      line = "*** #{WebkitPass.banner(skipped)} ***"
      RSpec.configuration.reporter.message("\n#{line}")
      warn line
    end
  end
end

RSpec.configure { |config| WebkitPass.install!(config) }
