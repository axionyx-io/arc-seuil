# frozen_string_literal: true

require "rails_helper"
require "open3"

# Exigences couvertes : SECU-02 (installation de production). Revue review_env_example_production (MEDIUM, G5 Axionyx du
# 16/11 08h18) : une production partie de .env.example (modèle du développement, adaptateurs « fake ») est refusée au
# démarrage par Seuil::Adapters.production_guard! (C17). Le modèle .env.production.example, chargé dans un processus
# Rails démarré en RAILS_ENV=production, passe la garde ; .env.example y est refusé (contre-épreuve).
RSpec.describe "Modèle du .env de production", type: :task do
  def parse(file)
    File.readlines(Rails.root.join(file)).filter_map do |line|
      next if line.strip.empty? || line.lstrip.start_with?("#")

      key, value = line.chomp.split("=", 2)
      [ key, value.to_s ]
    end.to_h
  end

  # Le .env du conteneur (développement) est écarté : chaque adaptateur vient du modèle, ou de rien (nil = retiré).
  # fill: true remplace chaque valeur à remplir par un secret généré, comme l'exploitant (ou bin/setup) ; sinon le
  # modèle est démarré TEL QUEL (seul l'hôte est donné : un SEUIL_HOST non rempli est refusé plus tôt encore).
  def boot(file, fill: true)
    model = parse(file)
    model = model.to_h { |key, value| [ key, Seuil::ProductionSecrets::PLACEHOLDERS.include?(value) ? SecureRandom.hex(32) : value ] } if fill
    adapters = ENV.keys.grep(/\ASEUIL_[A-Z_]+_ADAPTER\z/).index_with(nil)
    env = adapters.merge(model).merge("RAILS_ENV" => "production", "SEUIL_HOST" => "seuil.exemple.ch")
    Open3.capture2e(env, "bin/rails", "runner", "puts Seuil::Adapters::DOMAINS.to_h { |d| [ d, Seuil.config.dig(:adapters, d) ] }.to_json",
                    chdir: Rails.root.to_s)
  end

  it "ne met aucun adaptateur en « fake », règle chaque domaine, et passe la garde de production au démarrage" do
    model = parse(".env.production.example")
    adapters = model.select { |key, _| key.match?(/\ASEUIL_[A-Z_]+_ADAPTER\z/) }
    expect(adapters.values).not_to include("fake")
    expect(adapters.keys).to match_array(Seuil::Adapters::DOMAINS.map { |d| "SEUIL_#{d.to_s.upcase}_ADAPTER" })
    out, status = boot(".env.production.example")
    expect(status).to be_success, out.lines.last(5).join
    expect(JSON.parse(out.lines.last).values).not_to include("fake")
  end

  it "refuse au démarrage une production partie de .env.example (modèle du développement)" do
    out, status = boot(".env.example")
    expect(status).not_to be_success
    expect(out).to include("_ADAPTER=fake refusé en production")
  end

  # Revue review_0965ca79 (HIGH) : le modèle démarré TEL QUEL (secrets à <A_REMPLIR>) est refusé, chaque variable nommée.
  it "refuse le modèle démarré tel quel, en nommant chaque secret non rempli" do
    out, status = boot(".env.production.example", fill: false)
    expect(status).not_to be_success
    expect(out).to include("secrets refusés en production", "SEUIL_FILE_ENCRYPTION_KEY non rempli", "SECRET_KEY_BASE non rempli")
  end
end
