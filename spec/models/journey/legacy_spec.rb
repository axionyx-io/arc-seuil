# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, ADM-14, V2-14 (reprise sans perte : un parcours en liste avec ses règles « sauter
# l'écran si » donne, une fois converti en graphe, le même chemin pour toute combinaison de réponses).
RSpec.describe Journey::Legacy do
  fields = { "accompanied" => [ true, false ], "works" => %w[none electricity plumbing] }
  # Une réponse peut manquer (champ optionnel laissé vide) : elle ne déclenche alors aucune règle.
  answer_sets = [ nil, *fields["accompanied"] ].product([ nil, *fields["works"] ]).map do |accompanied, works|
    { "accompanied" => accompanied, "works" => works }.compact
  end

  def random_legacy(random, fields)
    middle = (%w[host form] + %w[policy tasks safety photo].select { random.rand < 0.6 }).shuffle(random: random)
    flow = [ "identity", *middle, "summary" ]
    form_at = flow.index("form")
    skippable = flow.each_with_index.select { |screen, index| index > form_at && VisitorType::RULE_SCREENS.include?(screen) }.map(&:first)
    rules = skippable.empty? ? [] : Array.new(random.rand(0..6)) do
      field = fields.keys.sample(random: random)
      { "skip" => skippable.sample(random: random), "field" => field, "equals" => fields[field].sample(random: random) }
    end
    [ flow, rules.uniq ]
  end

  [ 11, 2026, 1202, 314_159, 4_242 ].each do |seed|
    it "donne le même chemin que flow moins skipped_screens (graine #{seed}, 40 parcours × #{answer_sets.size} réponses)" do
      random = Random.new(seed)
      40.times do
        flow, rules = random_legacy(random, fields)
        legacy = with_tenant(Tenant.new) { VisitorType.new(flow: flow, flow_rules: rules) }
        document = described_class.document_for(flow, rules)
        expect(Journey::Validator.new(document).errors).to eq([]), { flow: flow, rules: rules }.inspect
        answer_sets.each do |answers|
          expected = LegacyFlowOracle.path(legacy.flow, legacy.flow_rules, answers)
          expect(Journey::Path.for(document, answers: answers)).to eq(expected), { flow: flow, rules: rules, answers: answers }.inspect
        end
      end
    end
  end

  it "fait sauter un écran visé par plusieurs règles dès que l'une d'elles s'applique, et plusieurs écrans par un même champ" do
    flow = %w[identity host form policy tasks summary]
    rules = [ { "skip" => "policy", "field" => "accompanied", "equals" => true },
              { "skip" => "policy", "field" => "works", "equals" => "none" },
              { "skip" => "tasks", "field" => "works", "equals" => "none" } ]
    document = described_class.document_for(flow, rules)
    expect(Journey::Path.for(document, answers: { "works" => "none" })).to eq(%w[identity host form summary])
    expect(Journey::Path.for(document, answers: { "accompanied" => true, "works" => "plumbing" })).to eq(%w[identity host form tasks summary])
    expect(Journey::Path.for(document, answers: {})).to eq(flow)
  end

  it "ignore une règle qui vise un écran absent du parcours, comme skipped_screens l'ignore au filtrage" do
    document = described_class.document_for(%w[identity host summary], [ { "skip" => "policy", "field" => "accompanied", "equals" => true } ])
    expect(Journey::Path.for(document, answers: { "accompanied" => true })).to eq(%w[identity host summary])
    expect(document["nodes"].map { |node| node["kind"] }).not_to include("branch")
  end
end
