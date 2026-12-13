# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261202190214_migrate_visitor_type_flows_to_journeys")

# Exigences couvertes : ADM-04, ADM-14, V2-14 (reprise sans perte : chaque type existant reçoit une version 1 figée
# tirée de son parcours en liste et de ses règles, qui donne le même chemin pour toute combinaison de réponses ; une
# règle dont le champ a été supprimé ne pouvait plus s'appliquer et n'est pas reprise, sans changer aucun chemin.)
RSpec.describe MigrateVisitorTypeFlowsToJourneys do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  around do |example|
    verbose = ActiveRecord::Migration.verbose
    ActiveRecord::Migration.verbose = false
    example.run
  ensure
    ActiveRecord::Migration.verbose = verbose
  end

  # Réponses possibles : chaque champ du type absent, oui/non ou chacune de ses options.
  def answer_sets(type)
    choices = type.form_fields.reject(&:standard?).map do |field|
      values = field.kind == "boolean" ? [ true, false ] : field.option_values
      [ nil, *values ].map { |value| value.nil? ? {} : { field.key => value } }
    end
    choices.reduce([ {} ]) { |sets, options| sets.product(options).map { |a, b| a.merge(b) } }
  end

  def list_field(type, key, values)
    create(:form_field, visitor_type: type, key: key, kind: "list",
                        options: values.map { |value| { "value" => value, "label_i18n" => { "fr" => value } } })
  end

  # Types par défaut d'Acme, dont l'intervenant avec trois règles sur deux champs.
  def acme_types_with_rules
    with_tenant(acme) do
      installed = VisitorType.install_defaults!
      contractor = installed.find { |type| type.key == "contractor" }
      create(:form_field, visitor_type: contractor, key: "accompanied", kind: "boolean")
      list_field(contractor, "works", %w[none electricity])
      contractor.reload.update!(flow: %w[identity host form policy tasks safety summary],
                                flow_rules: [ { "skip" => "policy", "field" => "accompanied", "equals" => true },
                                              { "skip" => "tasks", "field" => "works", "equals" => "none" },
                                              { "skip" => "safety", "field" => "works", "equals" => "none" } ])
      installed
    end
  end

  it "donne à chaque type de chaque entité une version 1 figée, au même chemin que flow moins skipped_screens" do
    types = acme_types_with_rules
    globex_type = with_tenant(globex) { create(:visitor_type, flow: %w[identity host summary]) }

    stats = described_class.new.convert!
    expect(stats).to include(types: types.size + 1, versions: types.size + 1, orphan_rules: 0)

    (types + [ globex_type ]).each do |type|
      with_tenant(type.tenant) do
        type.reload
        version = JourneyVersion.latest_frozen_for(type)
        expect(version).to have_attributes(number: 1, tenant_id: type.tenant_id, author_id: nil)
        expect(version.sha256).to eq(JourneyVersion.digest(version.document))
        expect(Journey::Validator.new(version.document, fields: Journey::Validator.fields_for(type))).to be_valid
        answer_sets(type).each do |answers|
          expect(Journey::Path.for(version.document, answers: answers)).to eq(LegacyFlowOracle.path(type.flow, type.flow_rules, answers)), [ type.key, answers ].inspect
        end
      end
    end
    expect(described_class.new.convert!).to include(versions: 0) # relançable : un type déjà repris ne l'est pas deux fois
  end

  it "abandonne la règle orpheline (champ supprimé depuis), compte sans donnée personnelle, chemin inchangé (m1)" do
    type = with_tenant(acme) do
      type = create(:visitor_type, flow: %w[identity host form policy safety summary])
      create(:form_field, visitor_type: type, key: "accompanied", kind: "boolean")
      gone = list_field(type, "works", %w[none electricity])
      type.reload.update!(flow_rules: [ { "skip" => "policy", "field" => "accompanied", "equals" => true },
                                 { "skip" => "safety", "field" => "works", "equals" => "none" } ])
      gone.destroy! # la suppression d'un champ ne revalide pas le type : la règle reste, orpheline
      type.reload
    end
    expect(type.flow_rules.size).to eq(2)

    migration = described_class.new
    output = []
    allow(migration).to receive(:say) { |message, *| output << message }
    expect(migration.convert!).to include(versions: 1, orphan_rules: 1, to_review: 0)
    expect(output.join("\n")).to match(/1 règle\(s\) orpheline\(s\)/)
    expect(output.join("\n")).not_to match(/works|accompanied/)

    with_tenant(acme) do
      version = JourneyVersion.latest_frozen_for(type)
      expect(Journey::Validator.new(version.document, fields: Journey::Validator.fields_for(type))).to be_valid
      # Toute réponse que la tablette peut envoyer (KioskArrival lit form.custom, les champs existants seuls) : même chemin.
      answer_sets(type).each do |answers|
        expect(Journey::Path.for(version.document, answers: answers)).to eq(LegacyFlowOracle.path(type.flow, type.flow_rules, answers)), answers.inspect
      end
    end
  end

  it "ne dépend d'aucun modèle applicatif : SQL et classes propres à la migration, Journey::Legacy sur le JSON seul (e3)" do
    source = File.read(Rails.root.join("db/migrate/20261202190214_migrate_visitor_type_flows_to_journeys.rb"))
    code = source.lines.reject { |line| line.strip.start_with?("#") }.join
    expect(code.scan(/\b(?:VisitorType|FormField|JourneyVersion|Visitor|Tenant|ApplicationRecord)\b/).uniq).to eq([])
  end
end
