# frozen_string_literal: true

# Firefox dans le banc (Axionyx 07/12 07h45, regeste clavier G M2 : le focus du jumeau de tablette se comporte autrement
# dans Firefox). Les exemples `:firefox` ne tournent que dans l'image des passes hors Chromium (docker/webkit.Dockerfile,
# WebKit ET Firefox, lancée par bin/webkit-pass). Ailleurs (image de test normale, bin/ci) ils sont exclus, jamais en
# silence : bannière « Firefox absent » avec le nombre d'exemples sautés. Demandée explicitement (SEUIL_FIREFOX=1) sans
# Firefox, la suite s'arrête en échec avant le premier exemple. Même forme que spec/support/webkit_pass.rb.
module FirefoxPass
  BANNER = "Firefox absent : exemples Firefox NON exécutés"

  module_function

  def browsers_path = ENV["PLAYWRIGHT_BROWSERS_PATH"].to_s

  def available?(path = browsers_path)
    !path.empty? && Dir.glob(File.join(path, "firefox-*", "INSTALLATION_COMPLETE")).any?
  end

  def requested? = ENV["SEUIL_FIREFOX"] == "1"

  def install!(config)
    return if available?

    if requested?
      warn "\n*** #{BANNER} : SEUIL_FIREFOX=1 demandé, mais aucun Firefox sous « #{browsers_path} ». Échec. ***\n"
      exit 1
    end
    config.filter_run_excluding :firefox
    config.after(:suite) do
      skipped = RSpec.world.all_examples.count { |example| example.metadata[:firefox] }
      next if skipped.zero?

      line = "*** #{BANNER} (#{skipped} exemple#{'s' if skipped > 1} :firefox sauté#{'s' if skipped > 1} ; image : bin/webkit-pass --build) ***"
      RSpec.configuration.reporter.message("\n#{line}")
      warn line
    end
  end
end

RSpec.configure { |config| FirefoxPass.install!(config) }
