# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : DISP-05, SECU-10 (outillage : contrôle de restauration, scripts de bin/ et de déploiement).
# Audit de recette du 17/11 : un générateur de .env écrivait SEUIL_DIRECTORY_ADAPTER=fake dans un .env de PRODUCTION,
# refusé au démarrage depuis C17. Garde : une seule source d'adaptateurs neutres (config/adapters_neutres.env), acceptée
# en production, et aucun générateur de .env n'écrit « fake ».
RSpec.describe "Générateurs de .env : jamais d'adaptateur factice", type: :task do
  let(:neutral_file) { Rails.root.join("config/adapters_neutres.env") }
  let(:neutral) { neutral_file.read.scan(/^SEUIL_([A-Z_]+)_ADAPTER=(\S+)$/).to_h { |domain, name| [ domain.downcase.to_sym, name ] } }
  # Tout fichier exécutable de l'outillage (script/, bin/, déploiement).
  let(:tooling) { Dir[Rails.root.join("{script,bin,deploy}/**/*")].select { |path| File.file?(path) && !path.end_with?(".md") } }

  it "donne un adaptateur neutre à chaque domaine, connu et accepté au démarrage en production" do
    expect(neutral.keys).to match_array(Seuil::Adapters::DOMAINS)
    expect(neutral.reject { |domain, name| Seuil::Adapters.known?(domain, name) }).to eq({})
    expect(neutral.values).not_to include("fake")
    allow(Seuil.config).to receive(:dig).and_call_original
    neutral.each { |domain, name| allow(Seuil.config).to receive(:dig).with(:adapters, domain).and_return(name) }
    expect { Seuil::Adapters.production_guard!(production: true, demo: false) }.not_to raise_error
  end

  it "n'écrit jamais un adaptateur factice dans un .env, dans aucun script, de bin/ ni de déploiement" do
    fake = /_ADAPTER["']?\s*[:=]\s*["']?fake\b/ # SEUIL_X_ADAPTER=fake, %s_ADAPTER=fake, "SEUIL_X_ADAPTER": "fake"
    offenders = tooling.flat_map do |path|
      File.readlines(path, encoding: "UTF-8").each_with_index.filter_map do |line, index|
        next if line.lstrip.start_with?("#") # commentaires (explications du garde-fou)
        next if line.include?("=fake$") # motif de RECHERCHE de pentest.sh (remplace fake par la valeur neutre)

        "#{Pathname(path).relative_path_from(Rails.root)}:#{index + 1}" if line.match?(fake)
      end
    end
    expect(offenders).to eq([])
  end

  it "fait lire config/adapters_neutres.env par bin/restore-check" do
    expect(Rails.root.join("bin/restore-check").read).to include("config/adapters_neutres.env")
  end
end
