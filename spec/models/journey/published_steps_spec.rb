# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-14 (revue de code du parcours V2-14, point p14-d ; décision Axionyx 02/12 00h38) : le `flow`
# servi aux tablettes d'avant la V2 (Journey::Published::Source#steps) suit l'ORDRE d'un parcours topologique stable du
# document (start → end ; voies d'un aiguillage dans l'ordre de ses arêtes), sans doublon, identité en tête et
# récapitulatif à la fin ; jamais l'ordre d'écriture des nœuds.
RSpec.describe Journey::Published do # étapes servies aux tablettes d'avant la V2 (p14-d)
  def steps_of(document) = Journey::Published::Source.new(document: document, version: nil).steps

  # Nœuds écrits dans le désordre ; l'aiguillage mène d'abord (première arête) au règlement, sinon à la photo ; deux
  # nœuds « form » sur deux voies.
  let(:branched) do
    { "version" => 1,
      "nodes" => [
        { "id" => "end", "kind" => "end" },
        { "id" => "summary", "kind" => "step", "step" => "summary" },
        { "id" => "photo", "kind" => "step", "step" => "photo" },
        { "id" => "form_b", "kind" => "step", "step" => "form" },
        { "id" => "policy", "kind" => "step", "step" => "policy" },
        { "id" => "form_a", "kind" => "step", "step" => "form" },
        { "id" => "accompagne", "kind" => "branch", "condition" => { "source" => "answer", "field" => "accompagne" } },
        { "id" => "host", "kind" => "step", "step" => "host" },
        { "id" => "start", "kind" => "start" },
        { "id" => "identity", "kind" => "step", "step" => "identity" }
      ],
      "edges" => [
        { "from" => "summary", "to" => "end" },
        { "from" => "start", "to" => "identity" },
        { "from" => "identity", "to" => "host" },
        { "from" => "host", "to" => "accompagne" },
        { "from" => "accompagne", "to" => "policy", "when" => { "equals" => true } },
        { "from" => "accompagne", "to" => "photo" },
        { "from" => "policy", "to" => "form_a" },
        { "from" => "photo", "to" => "form_b" },
        { "from" => "form_a", "to" => "summary" },
        { "from" => "form_b", "to" => "summary" }
      ] }
  end

  it "rend les étapes dans l'ordre topologique (voies dans l'ordre des arêtes), sans doublon" do
    expect(steps_of(branched)).to eq(%w[identity host policy photo form summary])
  end

  it "est stable : même document, même ordre, quel que soit l'ordre d'écriture des nœuds" do
    expect(steps_of(branched.merge("nodes" => branched["nodes"].reverse))).to eq(%w[identity host policy photo form summary])
  end

  it "parcours en liste tiré d'un type (Legacy) : l'ordre du parcours, aiguillage compris" do
    document = Journey::Legacy.document_for(%w[identity host form policy photo summary], [ { "skip" => "photo", "field" => "x", "equals" => true } ])
    expect(steps_of(document)).to eq(%w[identity host form policy photo summary])
  end

  it "garde l'identité en tête et le récapitulatif à la fin" do
    odd = { "version" => 1,
            "nodes" => [ { "id" => "start", "kind" => "start" }, { "id" => "s", "kind" => "step", "step" => "summary" },
                         { "id" => "h", "kind" => "step", "step" => "host" }, { "id" => "i", "kind" => "step", "step" => "identity" },
                         { "id" => "end", "kind" => "end" } ],
            "edges" => [ { "from" => "start", "to" => "h" }, { "from" => "h", "to" => "s" }, { "from" => "s", "to" => "i" }, { "from" => "i", "to" => "end" } ] }
    expect(steps_of(odd)).to eq(%w[identity host summary])
  end
end
