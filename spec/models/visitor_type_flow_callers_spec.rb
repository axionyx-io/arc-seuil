# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-14 (décision Axionyx 03/12 00h38 : relevé de tous les appelants du parcours en liste) : le parcours d'un type ne se lit
# plus que par Journey:: (graphe publié, rejoué). Le test lit l'arbre syntaxique (Prism) de app/, lib/ et db/ ; hors de
# Journey:: et de la liste blanche ci-dessous, tout appel à flow, flow_rules, screen?, skipped_screens ou safety_content?
# (et leurs écritures) échoue, avec le fichier, la ligne et la méthode qui l'entoure.
RSpec.describe VisitorType do # appelants du parcours en liste (V2-14, décision 03/12 00h38)
  # Où un appel reste légitime, et pourquoi. Chaque entrée : chemin (ou motif), méthodes englobantes (nil = tout le
  # fichier), noms permis.
  let(:allowed) do
    [
      { path: %r{\Aapp/models/journey/}, why: "Journey:: : bascule du parcours en liste vers le graphe (Legacy)" },
      { path: %r{\Adb/migrate/20261202190214_}, why: "reprise des parcours en liste en versions figées" },
      { path: "app/models/journey_version.rb", methods: %w[self.sync_legacy_draft!], why: "passerelle de création du brouillon" },
      # VisitorType : déclaration, normalisation et validation des colonnes (elles restent tant que la migration de retrait
      # n'est pas décidée) ; rule_field? garde la validation des règles quand un champ change (form_fields_controller).
      { path: "app/models/visitor_type.rb", methods: %w[install_defaults! flow_valid flow_rules_valid cast_rule_values rule_field?],
        why: "déclaration et validation des colonnes" },
      # RESTE UN APPELANT, hors de mes fichiers : spec/system/parcours/statistics_rates_spec.rb:28 (E6-UI) lit encore
      # VisitorType#screen?(:policy). À retirer avec la méthode dès que cette ligne lit le parcours publié.
      { path: "app/models/visitor_type.rb", methods: %w[screen?], why: "screen? gardée tant qu'un appelant de spec existe" },
      # Colonne de CheckIn (écrans sautés relevés à l'arrivée), pas une lecture du parcours d'un type.
      { path: "app/services/statistics.rb", receiver: "check_in", names: %i[skipped_screens], why: "colonne de CheckIn" }
    ]
  end

  let(:calls) { FlowCallFinder.scan }

  def allowed?(call)
    allowed.any? do |rule|
      (rule[:path].is_a?(Regexp) ? call[:path].match?(rule[:path]) : call[:path] == rule[:path]) &&
        (rule[:methods].nil? || rule[:methods].include?(call[:method])) &&
        (rule[:receiver].nil? || call[:receiver] == rule[:receiver]) &&
        (rule[:names].nil? || rule[:names].include?(call[:name]))
    end
  end

  # Un appel dont le receveur est Journey ou Journey::… passe par Journey:: (ex. Journey.safety_content?(type)).
  def through_journey?(call) = call[:receiver].to_s.match?(/\A(::)?Journey(::|\z)/)

  it "trouve les appels connus (le test lit vraiment le code)" do
    expect(calls.map { |call| call[:path] }).to include("app/models/journey/legacy.rb", "app/models/visitor_type.rb")
    expect(calls).to include(a_hash_including(path: "app/services/safety_briefing.rb", name: :safety_content?, receiver: "Journey"))
  end

  it "aucun appel au parcours en liste d'un type hors de Journey:: et de la liste blanche" do
    offending = calls.reject { |call| through_journey?(call) || allowed?(call) }
    expect(offending).to be_empty, lambda {
      "Lecture du parcours d'un type hors de Journey:: (lire Journey::Published / Journey::Replay) :\n" +
        offending.map { |call| "  #{call[:where]} (#{call[:method] || 'hors méthode'})  #{call[:source]}" }.join("\n")
    }
  end

  it "VisitorType ne définit plus skipped_screens, screen_active? ni safety_content?" do
    expect(described_class.instance_methods).not_to include(:skipped_screens, :screen_active?, :safety_content?)
  end
end
