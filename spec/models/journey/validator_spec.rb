# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, ADM-14, V2-14 (un parcours impossible est refusé avec une raison que l'éditeur
# dit en clair : clés i18n et détails, jamais de texte en dur).
RSpec.describe Journey::Validator do
  def node(id, kind, extra = {}) = { "id" => id, "kind" => kind }.merge(extra)
  def step(id, name = id) = node(id, "step", "step" => name)
  def edge(from, to, equals = :none) = { "from" => from, "to" => to }.merge(equals == :none ? {} : { "when" => { "equals" => equals } })

  # identity → host → form → [branche] → summary, avec une voie optionnelle par la photo.
  def document(nodes: nil, edges: nil)
    { "version" => 1,
      "nodes" => nodes || [ node("start", "start"), step("identity"), step("host"), step("form"),
                            node("b", "branch", "condition" => { "source" => "answer", "field" => "heights" }),
                            step("photo"), step("summary"), node("end", "end") ],
      "edges" => edges || [ edge("start", "identity"), edge("identity", "host"), edge("host", "form"), edge("form", "b"),
                            edge("b", "photo", true), edge("b", "summary"), edge("photo", "summary"), edge("summary", "end") ] }
  end

  def keys(doc, **options) = described_class.new(doc, **options).errors.map { |error| error[:key] }

  let(:fields) do
    { "heights" => { "kind" => "boolean", "options" => [], "standard" => false },
      "works" => { "kind" => "list", "options" => %w[none electricity], "standard" => false },
      "note" => { "kind" => "text", "options" => [], "standard" => false },
      "company" => { "kind" => "text", "options" => [], "standard" => true } }
  end

  it "accepte un parcours bien formé, avec ou sans les champs du type" do
    expect(described_class.new(document).errors).to eq([])
    expect(described_class.new(document, fields: fields)).to be_valid
  end

  it "connaît au moins tous les écrans du kiosque actuel" do
    expect(Journey::Steps::CATALOG.keys).to include(*VisitorType::SCREENS)
  end

  it "rend des clés i18n sous journey.errors et des détails, sans phrase" do
    errors = described_class.new(document(edges: document["edges"] - [ edge("identity", "host") ] + [ edge("identity", "form") ])).errors
    expect(errors).to all(include(key: a_string_starting_with("journey.errors."), details: a_kind_of(Hash)))
  end

  it "refuse une forme invalide" do
    expect(keys(nil)).to eq([ "journey.errors.malformed" ])
    expect(keys(document.merge("version" => 2))).to eq([ "journey.errors.version" ])
    expect(keys(document(nodes: document["nodes"] + [ step("identity") ]))).to include("journey.errors.duplicate_id")
    expect(keys(document(nodes: document["nodes"] + [ step("x", "teleport") ]))).to include("journey.errors.unknown_step")
    expect(keys(document(nodes: document["nodes"] + [ node("z", "portal") ]))).to include("journey.errors.unknown_kind")
    expect(keys(document(edges: document["edges"] + [ edge("photo", "nowhere") ]))).to include("journey.errors.unknown_node")
    expect(keys(document(nodes: document["nodes"].map { |n| n["id"] == "b" ? n.merge("condition" => { "source" => "moon" }) : n })))
      .to include("journey.errors.condition")
    expect(keys(document(edges: document["edges"].map { |e| e == edge("identity", "host") ? edge("identity", "host", true) : e })))
      .to include("journey.errors.when_outside_branch")
  end

  it "exige un seul début et une seule fin, une sortie par étape et un « sinon » par aiguillage" do
    expect(keys(document(nodes: document["nodes"] + [ node("start2", "start") ], edges: document["edges"] + [ edge("start2", "host") ])))
      .to include("journey.errors.start_count")
    expect(keys(document(nodes: document["nodes"] + [ node("end2", "end") ]))).to include("journey.errors.end_count")
    expect(keys(document(edges: document["edges"] + [ edge("identity", "form") ]))).to include("journey.errors.step_exits")
    without_else = document["edges"].map { |e| e == edge("b", "summary") ? edge("b", "summary", false) : e }
    expect(keys(document(edges: without_else))).to include("journey.errors.branch_else")
    duplicate_value = document["edges"] + [ edge("b", "summary", true) ]
    expect(keys(document(edges: duplicate_value))).to include("journey.errors.branch_duplicate_value")
  end

  it "refuse une boucle et un nœud qui ne mène nulle part" do
    looping = document(edges: document["edges"] - [ edge("photo", "summary") ] + [ edge("photo", "form") ])
    expect(keys(looping)).to include("journey.errors.cycle")
    orphan = document(nodes: document["nodes"] + [ step("safety") ], edges: document["edges"] + [ edge("safety", "summary") ])
    expect(keys(orphan)).to include("journey.errors.unreachable")
  end

  it "exige identité en tête, hôte et récapitulatif sur chaque chemin, récapitulatif juste avant la fin" do
    host_bypassed = document(edges: document["edges"] - [ edge("identity", "host") ] +
                                    [ edge("identity", "hb"), edge("hb", "host", true), edge("hb", "form") ],
                             nodes: document["nodes"] + [ node("hb", "branch", "condition" => { "source" => "fact", "fact" => "returning" }) ])
    expect(described_class.new(host_bypassed).errors).to include(key: "journey.errors.required_step", details: { step: "host" })
    identity_late = document(edges: [ edge("start", "host"), edge("host", "identity"), edge("identity", "form"), edge("form", "b"),
                                      edge("b", "photo", true), edge("b", "summary"), edge("photo", "summary"), edge("summary", "end") ])
    expect(keys(identity_late)).to include("journey.errors.identity_first")
    summary_early = document(edges: [ edge("start", "identity"), edge("identity", "host"), edge("host", "form"), edge("form", "summary"),
                                      edge("summary", "b"), edge("b", "photo", true), edge("b", "end"), edge("photo", "end") ])
    expect(keys(summary_early)).to include("journey.errors.summary_last")
  end

  it "refuse une étape jouée deux fois sur un même chemin, mais l'accepte sur deux voies parallèles" do
    twice = document(nodes: document["nodes"] + [ step("photo2", "photo") ],
                     edges: document["edges"] - [ edge("photo", "summary") ] + [ edge("photo", "photo2"), edge("photo2", "summary") ])
    expect(described_class.new(twice).errors).to include(key: "journey.errors.step_repeated", details: { step: "photo", node: "photo2" })
    parallel = document(nodes: document["nodes"] + [ step("photo2", "photo") ],
                        edges: document["edges"] - [ edge("b", "summary") ] + [ edge("b", "photo2"), edge("photo2", "summary") ])
    expect(keys(parallel)).not_to include("journey.errors.step_repeated")
  end

  it "refuse un aiguillage sur une réponse placé avant le formulaire" do
    early = document(edges: [ edge("start", "identity"), edge("identity", "b"), edge("b", "photo", true), edge("b", "host"),
                              edge("photo", "host"), edge("host", "form"), edge("form", "summary"), edge("summary", "end") ])
    expect(keys(early)).to include("journey.errors.answer_before_form")
  end

  it "refuse aussi l'aiguillage sur une réponse quand l'étape Questions est descendue sous lui (N1, maquette)" do
    form_below = document(edges: [ edge("start", "identity"), edge("identity", "host"), edge("host", "b"), edge("b", "photo", true),
                                   edge("b", "form"), edge("photo", "form"), edge("form", "summary"), edge("summary", "end") ])
    expect(described_class.new(form_below).errors).to include(key: "journey.errors.answer_before_form", details: { node: "b" })
    # Questions sur une seule des deux voies qui mènent à l'aiguillage : refusé aussi (la réponse peut manquer).
    one_lane = document(nodes: document["nodes"] + [ node("a", "branch", "condition" => { "source" => "fact", "fact" => "returning" }) ],
                        edges: [ edge("start", "identity"), edge("identity", "host"), edge("host", "a"), edge("a", "form", true),
                                 edge("a", "b"), edge("form", "b"), edge("b", "photo", true), edge("b", "summary"),
                                 edge("photo", "summary"), edge("summary", "end") ])
    expect(keys(one_lane)).to include("journey.errors.answer_before_form")
  end

  it "vérifie le champ cité et ses valeurs quand on lui donne les champs du type" do
    with_condition = lambda do |condition, value|
      document(nodes: document["nodes"].map { |n| n["id"] == "b" ? n.merge("condition" => condition) : n },
               edges: document["edges"].map { |e| e == edge("b", "photo", true) ? edge("b", "photo", value) : e })
    end
    expect(keys(with_condition.({ "source" => "answer", "field" => "ghost" }, true), fields: fields)).to include("journey.errors.unknown_field")
    expect(keys(with_condition.({ "source" => "answer", "field" => "note" }, "x"), fields: fields)).to include("journey.errors.field_kind")
    expect(keys(with_condition.({ "source" => "answer", "field" => "company" }, "x"), fields: fields)).to include("journey.errors.field_kind")
    expect(keys(with_condition.({ "source" => "answer", "field" => "works" }, "plumbing"), fields: fields)).to include("journey.errors.value")
    expect(keys(with_condition.({ "source" => "answer", "field" => "heights" }, "yes"), fields: fields)).to include("journey.errors.value")
    expect(keys(with_condition.({ "source" => "answer", "field" => "works" }, "electricity"), fields: fields)).to eq([])
  end

  it "vérifie la valeur attendue d'un fait du contexte" do
    with_condition = lambda do |condition, value|
      document(nodes: document["nodes"].map { |n| n["id"] == "b" ? n.merge("condition" => condition) : n },
               edges: document["edges"].map { |e| e == edge("b", "photo", true) ? edge("b", "photo", value) : e })
    end
    expect(keys(with_condition.({ "source" => "fact", "fact" => "locale" }, "xx"))).to include("journey.errors.value")
    expect(keys(with_condition.({ "source" => "fact", "fact" => "returning" }, "yes"))).to include("journey.errors.value")
    expect(keys(with_condition.({ "source" => "fact", "fact" => "locale" }, "de"))).to eq([])
  end

  it "tire les champs du type de ses champs de formulaire" do
    acme = create(:tenant, :acme)
    with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      create(:form_field, visitor_type: type, key: "heights", kind: "boolean")
      fields = described_class.fields_for(type.reload)
      expect(fields["heights"]).to eq("kind" => "boolean", "options" => [], "standard" => false)
      expect(fields["last_name"]).to include("standard" => true)
    end
  end

  it "plafonne la taille : 60 nœuds, 20 aiguillages, 200 arêtes, 4 Ko de réglages par étape, 64 Ko de document (m2)" do
    edges = (1..200).map { edge("photo", "summary") }
    expect(described_class.new(document(edges: document["edges"] + edges)).errors)
      .to eq([ { key: "journey.errors.too_many_edges", details: { max: 200 } } ])
    heavy = document(nodes: document["nodes"].map { |n| n["id"] == "photo" ? n.merge("settings" => { "note" => "x" * 4100 }) : n })
    expect(described_class.new(heavy).errors).to include(key: "journey.errors.settings_too_large", details: { node: "photo", max: 4096 })
    light = document(nodes: document["nodes"].map { |n| n["id"] == "photo" ? n.merge("settings" => { "note" => "x" * 4000 }) : n })
    expect(keys(light)).to eq([])
    huge = document.merge("padding" => "x" * 70_000)
    expect(described_class.new(huge).errors).to eq([ { key: "journey.errors.document_too_large", details: { max: 65_536 } } ])
  end

  it "plafonne la taille : 60 nœuds, 20 aiguillages" do
    many = (1..60).map { |i| step("x#{i}", "photo") }
    expect(keys(document(nodes: document["nodes"] + many))).to include("journey.errors.too_many_nodes")
    branches = (1..20).map { |i| node("c#{i}", "branch", "condition" => { "source" => "fact", "fact" => "returning" }) }
    expect(keys(document(nodes: document["nodes"] + branches))).to include("journey.errors.too_many_branches")
  end
end
