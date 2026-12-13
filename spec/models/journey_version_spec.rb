# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, ADM-14, V2-14 (versions du parcours : un brouillon par type, des versions figées en
# ajout seul, la dernière version figée retrouvable ; journal d'audit à l'enregistrement et à la fixation).
RSpec.describe JourneyVersion do
  let(:acme) { create(:tenant, :acme) }
  let(:author) { create(:user) }

  around { |example| with_tenant(acme) { example.run } }

  def type_with_rule
    type = create(:visitor_type, flow: %w[identity host form policy summary])
    create(:form_field, visitor_type: type, key: "accompanied", kind: "boolean")
    type.reload.update!(flow_rules: [ { "skip" => "policy", "field" => "accompanied", "equals" => true } ])
    type
  end

  it "tire le premier brouillon du parcours en liste du type, règles comprises, et le retrouve ensuite" do
    type = type_with_rule
    described_class.drafts.where(visitor_type_id: type.id).delete_all # brouillon de création (sans la règle posée ensuite)
    draft = described_class.draft_for(type)
    expect(draft).to be_persisted.and(have_attributes(frozen_at: nil, number: nil, visitor_type_id: type.id))
    expect(draft.document).to eq(Journey::Legacy.document_for(type.flow, type.flow_rules))
    expect(draft.sha256).to eq(described_class.digest(draft.document))
    expect(described_class.draft_for(type)).to eq(draft)
  end

  it "calcule une empreinte qui ne dépend pas de l'ordre des clés" do
    expect(described_class.digest({ "b" => 1, "a" => { "d" => 2, "c" => 3 } })).to eq(described_class.digest({ "a" => { "c" => 3, "d" => 2 }, "b" => 1 }))
  end

  it "garantit par la base un seul brouillon par type" do
    type = create(:visitor_type)
    described_class.draft_for(type)
    duplicate = described_class.new(visitor_type_id: type.id, document: Journey::Legacy.document_for(type.flow, []),
                                    sha256: "0" * 64, public_id: SecureRandom.uuid_v7)
    expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "enregistre le brouillon, le journalise, puis le fige en version 1 avec son auteur" do
    type = type_with_rule
    draft = described_class.draft_for(type)
    edited = Journey::Legacy.document_for(%w[identity host form summary], [])
    expect { draft.save_draft!(edited, author: author) }.to change { AuditEvent.where(action: "journey.draft_saved").count }.by(1)
    expect(draft.reload.document).to eq(edited)

    first = draft.freeze!(author: author)
    expect(first).to have_attributes(number: 1, author_id: author.id, frozen_at: be_present)
    expect(AuditEvent.where(action: "journey.version_frozen").last.after).to include(type.public_id, first.sha256)
    expect(described_class.latest_frozen_for(type)).to eq(first)
  end

  it "repart de la dernière version figée pour le brouillon suivant, figé en version 2" do
    type = type_with_rule
    first = described_class.draft_for(type).freeze!(author: author)
    second_draft = described_class.draft_for(type)
    expect(second_draft).not_to eq(first)
    expect(second_draft.document).to eq(first.document)
    expect(second_draft.freeze!(author: author).number).to eq(2)
    expect(described_class.latest_frozen_for(type).number).to eq(2)
  end

  it "refuse de figer un parcours impossible, avec les erreurs du validateur et les champs du type" do
    type = type_with_rule
    draft = described_class.draft_for(type)
    broken = Journey::Legacy.document_for(%w[identity host form summary], [])
    broken["nodes"] << { "id" => "b", "kind" => "branch", "condition" => { "source" => "answer", "field" => "ghost" } }
    draft.save_draft!(broken)
    expect { draft.freeze! }.to raise_error(JourneyVersion::Invalid) { |error| expect(error.errors.map { |e| e[:key] }).to include("journey.errors.unknown_field") }
    expect(draft.reload.frozen_at).to be_nil
  end

  it "accepte un brouillon incomplet (travail en cours) mais pas un document qui n'est pas un objet ou trop gros" do
    draft = described_class.draft_for(create(:visitor_type))
    expect { draft.save_draft!({ "version" => 1, "nodes" => [], "edges" => [] }) }.not_to raise_error
    expect { draft.save_draft!([]) }.to raise_error(ActiveRecord::RecordInvalid)
    expect { draft.save_draft!({ "pad" => "x" * 70_000 }) }.to raise_error(ActiveRecord::RecordInvalid)
  end

  it "ne modifie ni ne supprime jamais une version figée, même par SQL (trigger)" do
    type = create(:visitor_type)
    frozen = described_class.draft_for(type).freeze!
    expect { frozen.save_draft!(frozen.document) }.to raise_error(ActiveRecord::ReadOnlyRecord)
    connection = described_class.connection
    expect { connection.execute("UPDATE journey_versions SET sha256 = 'x' WHERE id = #{frozen.id}") }
      .to raise_error(ActiveRecord::StatementInvalid, /append-only/)
    expect { connection.execute("UPDATE journey_versions SET frozen_at = NULL WHERE id = #{frozen.id}") }
      .to raise_error(ActiveRecord::StatementInvalid, /append-only/)
    expect { connection.execute("DELETE FROM journey_versions WHERE id = #{frozen.id}") }
      .to raise_error(ActiveRecord::StatementInvalid, /append-only/)
    draft = described_class.draft_for(type)
    expect { connection.execute("UPDATE journey_versions SET visitor_type_id = 0 WHERE id = #{draft.id}") }
      .to raise_error(ActiveRecord::StatementInvalid, /append-only/)
  end

  it "abandonne le brouillon avec le type supprimé et garde les versions figées comme preuve" do
    type = create(:visitor_type)
    frozen = described_class.draft_for(type).freeze!
    draft = described_class.draft_for(type)
    type.destroy!
    expect(described_class.exists?(draft.id)).to be(false)
    expect(described_class.exists?(frozen.id)).to be(true)
  end

  it "relie un passage à la version figée suivie, jamais à un brouillon" do
    type = create(:visitor_type)
    frozen = described_class.draft_for(type).freeze!
    check_in = create(:check_in, visit: create(:visit, visitor_type: type))
    check_in.update!(journey_version: frozen)
    expect(check_in.reload.journey_version).to eq(frozen)
    check_in.journey_version = described_class.draft_for(type)
    expect(check_in).not_to be_valid
  end

  it "distingue dans l'empreinte false, nil et une clé absente (e1)" do
    digests = [ { "equals" => false }, { "equals" => nil }, {} ].map { |document| described_class.digest(document) }
    expect(digests.uniq.size).to eq(3)
    expect(described_class.digest({ equals: false })).to eq(digests.first)
  end

  it "fige sous le verrou de la ligne du brouillon : verrou, puis relecture, validation et empreinte (e2)" do
    type = create(:visitor_type)
    draft = described_class.draft_for(type)
    calls = []
    allow(draft).to receive(:lock!).and_wrap_original { |original, *args| calls << :lock && original.call(*args) }
    allow(Journey::Validator).to receive(:new).and_wrap_original { |original, *args, **opts| calls << :validate && original.call(*args, **opts) }
    draft.freeze!
    expect(calls.first(2)).to eq(%i[lock validate])
  end

  it "fige le document tel qu'il est en base sous le verrou, pas une copie périmée en mémoire (e2)" do
    type = create(:visitor_type, flow: %w[identity host form policy summary])
    stale = described_class.draft_for(type)
    newer = Journey::Legacy.document_for(%w[identity host summary], [])
    described_class.find(stale.id).save_draft!(newer)
    frozen = stale.freeze!
    expect(frozen.document).to eq(newer)
    expect(frozen.sha256).to eq(described_class.digest(newer))
  end

  it "refuse sur un passage une version d'un autre type que celui de la visite (e4)" do
    type = create(:visitor_type)
    other = described_class.draft_for(create(:visitor_type)).freeze!
    check_in = create(:check_in, visit: create(:visit, visitor_type: type))
    check_in.journey_version = other
    expect(check_in).not_to be_valid
    expect(check_in.errors[:journey_version]).to be_present
  end

  describe "brouillon suivi de l'écran actuel du type (E-M1 a, jusqu'à E6)" do
    it "un type créé reçoit son brouillon, tiré de son parcours en liste" do
      type = create(:visitor_type, flow: %w[identity host policy summary])
      draft = described_class.drafts.find_by(visitor_type_id: type.id)
      expect(draft&.document).to eq(Journey::Legacy.document_for(%w[identity host policy summary], []))
    end

    # V2-14 (E6) : le parcours ne s'écrit plus que dans l'onglet Parcours ; flow et flow_rules ne touchent plus le brouillon.
    it "modifier le parcours ou les règles du type ne touche ni le brouillon ni une version figée" do
      type = type_with_rule
      draft = described_class.draft_for(type)
      before = draft.slice(:document, :sha256)
      type.update!(flow: %w[identity host form summary], flow_rules: [])
      expect(described_class.drafts.find_by!(visitor_type_id: type.id).slice(:document, :sha256)).to eq(before)
      frozen = described_class.draft_for(type).freeze!
      type.update!(flow: %w[identity host summary])
      expect(frozen.reload.slice(:document, :sha256)).to eq(before)
    end

    it "garde les règles qui peuvent s'appliquer (Journey::Legacy.from)" do
      type = type_with_rule
      described_class.drafts.where(visitor_type_id: type.id).delete_all # brouillon de création (sans la règle posée ensuite)
      expect(described_class.draft_for(type).document).to eq(Journey::Legacy.from(type))
      expect(Journey::Legacy.from(type)).to eq(Journey::Legacy.document_for(type.flow, type_rule))
    end
  end

  def type_rule = [ { "skip" => "policy", "field" => "accompanied", "equals" => true } ]
end
