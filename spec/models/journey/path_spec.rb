# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, ADM-14, V2-14 (parcours du kiosque en graphe : le serveur et la tablette jouent le
# même chemin ; les épreuves de spec/fixtures/journeys sont lues aussi par app/frontend/lib/journey.spec.ts).
RSpec.describe Journey::Path do
  fixtures = Dir[Rails.root.join("spec/fixtures/journeys/*.json")].sort.map { |file| [ File.basename(file, ".json"), JSON.parse(File.read(file)) ] }

  it "lit au moins les épreuves des cinq types par défaut, l'aiguillage qui se rejoint, les faits et les règles multiples" do
    names = fixtures.map(&:first)
    expect(names).to include(*VisitorType::DEFAULTS.keys.map { |key| "legacy_#{key}" }, "branch_join", "facts", "legacy_rules_multiple", "policy_due")
  end

  fixtures.each do |name, fixture|
    describe name do
      it "est un document valide" do
        expect(Journey::Validator.new(fixture["document"]).errors).to eq([])
      end

      fixture["cases"].each_with_index do |example, index|
        it "cas #{index + 1} : #{example["context"].to_json}" do
          expect(described_class.for(fixture["document"], example["context"])).to eq(example["path"])
          next unless example["nodes"]

          expect(described_class.nodes_for(fixture["document"], example["context"]).map { |node| node["id"] }).to eq(example["nodes"])
        end
      end

      next unless fixture["legacy"]

      it "est exactement le document que Journey::Legacy tire du parcours en liste" do
        expect(Journey::Legacy.document_for(fixture["legacy"]["flow"], fixture["legacy"]["flow_rules"])).to eq(fixture["document"])
      end
    end
  end

  it "accepte un contexte à clés symboles" do
    document = fixtures.to_h.fetch("branch_join")["document"]
    expect(described_class.for(document, answers: { heights: true })).to eq(%w[identity host form safety tasks policy summary])
  end

  it "remet le règlement dû avec les réglages de la première étape « policy » du document, juste avant le récapitulatif (M1)" do
    document = fixtures.to_h.fetch("policy_due")["document"]
    nodes = described_class.nodes_for(document, facts: { returning: true, policy_due: true })
    expect(nodes[-2]).to eq("id" => "rules", "kind" => "step", "step" => "policy", "settings" => { "documents" => %w[house_rules privacy] })
    expect(Journey::Steps::FACTS).to include("policy_due" => :boolean)
  end

  it "lève InvalidDocument pour un document mal formé, comme pathFor (m3)" do
    [ {}, { "nodes" => "x", "edges" => [] }, { "nodes" => [], "edges" => nil }, { "nodes" => [ { "kind" => "start" } ], "edges" => [] },
      { "nodes" => [ "start" ], "edges" => [] }, { "nodes" => [ { "id" => "start", "kind" => "start" } ], "edges" => [ "x" ] } ].each do |bad|
      expect { described_class.for(bad, {}) }.to raise_error(Journey::InvalidDocument), bad.inspect
    end
  end

  it "refuse de jouer un document sans début ou qui boucle, au lieu de tourner sans fin" do
    looping = { "version" => 1,
                "nodes" => [ { "id" => "start", "kind" => "start" }, { "id" => "a", "kind" => "step", "step" => "identity" },
                             { "id" => "b", "kind" => "step", "step" => "host" } ],
                "edges" => [ { "from" => "start", "to" => "a" }, { "from" => "a", "to" => "b" }, { "from" => "b", "to" => "a" } ] }
    expect { described_class.for(looping, {}) }.to raise_error(Journey::InvalidDocument)
    expect { described_class.for({ "version" => 1, "nodes" => [], "edges" => [] }, {}) }.to raise_error(Journey::InvalidDocument)
  end
end
