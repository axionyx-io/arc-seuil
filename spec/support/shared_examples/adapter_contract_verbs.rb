# frozen_string_literal: true

# Défense en profondeur : le verbe HTTP d'un contrat d'interface (config/*_contract.yml) est pris
# dans la liste fermée Seuil::Http::Verbs::ALLOWED, jamais résolu par son nom (Net::HTTP.const_get(« File ») rendait la
# classe File). Un verbe hors liste est refusé au CHARGEMENT du contrat, fichier ou contrat passé à l'adaptateur, avec
# une erreur claire, et aucune requête ne part. `entry` : chemin de l'entrée corrompue dans le contrat.
RSpec.shared_examples "contrat d'interface : verbe HTTP hors liste refusé au chargement" do |entry|
  let(:file_contract) do
    described_class.contract.deep_dup.tap { |contract| entry.reduce(contract) { |node, key| node.fetch(key) }[:method] = "FILE" }
  end
  let(:refusal) { /verbe HTTP "FILE" hors liste \(#{Regexp.escape(entry.join('.'))}\) ; permis : GET, HEAD, POST, PUT, PATCH, DELETE/ }

  it "contrat lu d'un fichier avec le verbe FILE (#{entry.join('.')}) : refusé à la lecture du fichier, qui est nommé" do
    path = Rails.root.join("tmp/contrat-verbe-file-#{SecureRandom.hex(4)}.yml")
    File.write(path, file_contract.deep_stringify_keys.to_yaml)
    stub_const("#{described_class}::CONTRACT_PATH", path)
    described_class.instance_variable_set(:@contract, nil)
    expect { described_class.contract }.to raise_error(Seuil::Http::Verbs::UnknownVerb) { |error|
      expect(error.message).to start_with("contrat #{path.relative_path_from(Rails.root)} : ").and(match(refusal))
    }
  ensure
    described_class.instance_variable_set(:@contract, nil) # le vrai contrat est relu par l'exemple suivant
    FileUtils.rm_f(path) if path
  end

  it "contrat passé à l'adaptateur avec le verbe FILE (#{entry.join('.')}) : refusé à la construction, aucune requête" do
    expect { described_class.new(config: config, contract: file_contract) }.to raise_error(Seuil::Http::Verbs::UnknownVerb, refusal)
    expect(WebMock).not_to have_requested(:any, /.*/)
  end

  it "le contrat livré ne porte que des verbes de la liste" do
    expect { Seuil::Http::Verbs.load_contract(described_class::CONTRACT_PATH) }.not_to raise_error
  end
end
