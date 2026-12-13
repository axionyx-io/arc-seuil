# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-14 (règles conditionnelles du parcours : l'écran suivant dépend d'une réponse).
# V2-14 (décision 03/12 00h38) : la règle n'est plus jouée par VisitorType (méthodes retirées) mais par le parcours
# tiré du type (Journey::Legacy) puis rejoué (Journey::Path) ; ces exemples le vérifient sur le chemin rendu.
RSpec.describe VisitorType do # règles du parcours en liste (ADM-14)
  let(:acme) { create(:tenant, :acme) }
  let(:type) do
    with_tenant(acme) do
      described_class.install_defaults!
      described_class.find_by!(key: "contractor").tap do |t| # identity host form policy tasks summary
        create(:form_field, visitor_type: t, key: "accompagne", kind: "boolean")
        create(:form_field, visitor_type: t, key: "travaux", kind: "list",
                            options: [ { "value" => "aucun", "label_i18n" => { "fr" => "Aucun" } },
                                       { "value" => "electricite", "label_i18n" => { "fr" => "Électricité" } } ])
        create(:form_field, visitor_type: t, key: "remarque", kind: "text")
      end
    end
  end

  def rules(*list) = with_tenant(acme) { type.reload.tap { |t| t.flow_rules = list } }

  it "accepte une règle sur un champ liste ou oui/non, vers un écran placé après le formulaire" do
    candidate = rules({ "skip" => "policy", "field" => "accompagne", "equals" => "true" },
                      { "skip" => "tasks", "field" => "travaux", "equals" => "aucun" })
    expect(with_tenant(acme) { candidate.valid? }).to be(true)
    expect(candidate.flow_rules.first["equals"]).to be(true) # « true » d'un formulaire typé comme au kiosque
  end

  it "refuse un champ texte, standard ou inconnu, une valeur hors liste, un écran obligatoire ou placé avant le formulaire" do
    [
      { "skip" => "policy", "field" => "remarque", "equals" => "x" },
      { "skip" => "policy", "field" => "company", "equals" => "Globex SA" },
      { "skip" => "policy", "field" => "inconnu", "equals" => true },
      { "skip" => "tasks", "field" => "travaux", "equals" => "plomberie" },
      { "skip" => "summary", "field" => "accompagne", "equals" => true },
      { "skip" => "host", "field" => "accompagne", "equals" => true },
      { "skip" => "policy", "field" => "accompagne", "equals" => true, "extra" => 1 }
    ].each do |rule|
      expect(with_tenant(acme) { rules(rule).valid? }).to be(false), rule.inspect
    end
    with_tenant(acme) do
      before_form = type.reload.tap { |t| t.flow = %w[identity host policy form summary] }
      before_form.flow_rules = [ { "skip" => "policy", "field" => "accompagne", "equals" => true } ]
      expect(before_form).not_to be_valid
    end
    expect(with_tenant(acme) { rules(*Array.new(21) { |i| { "skip" => "policy", "field" => "accompagne", "equals" => i.even? } }).valid? }).to be(false)
  end

  def path(candidate, answers) = Journey::Path.for(Journey::Legacy.document_for(candidate.flow, candidate.flow_rules), answers: answers)

  it "saute l'écran quand la réponse typée vaut la valeur, et seulement alors (chemin tiré du type)" do
    candidate = rules({ "skip" => "policy", "field" => "accompagne", "equals" => true })
    expect(path(candidate, "accompagne" => true)).to eq(%w[identity host form tasks summary])
    expect(path(candidate, "accompagne" => false)).to eq(%w[identity host form policy tasks summary])
    expect(path(candidate, {})).to eq(%w[identity host form policy tasks summary])
  end

  it "garde un type créé avant ADM-14 (règles nulles) valide" do
    with_tenant(acme) do
      type.update_column(:flow_rules, nil) # rubocop:disable Rails/SkipsModelValidations
      expect(type.reload).to be_valid
      expect(Journey::Legacy.from(type.reload)).to eq(Journey::Legacy.document_for(type.flow, []))
    end
  end
end
