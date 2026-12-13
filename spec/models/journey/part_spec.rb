# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-14 (E6), V2-18 (contrat du jumeau et de la publication §3, décision 23h03, revue E6 B1) : preview est une
# lecture PURE qui rend le JSON que freeze! rendrait ; freeze! seul fige, et seulement à la publication ; check rend
# les messages d'un brouillon impossible sans lever ; check_snapshot relit une part figée avec les champs actuels.
RSpec.describe Journey::Part do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let!(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "visitor") } }
  let(:shorter) { Journey::Legacy.document_for(%w[identity host summary], []) }
  let(:impossible) { Journey::Legacy.document_for(%w[host identity summary], []) }

  # Ce que l'accueil affiche, figé avec le parcours.
  def shown = with_tenant(acme) { visitor_type.reload.then { |type| { "position" => type.position, "name_i18n" => type.name_i18n } } }

  def counts = [ JourneyVersion.unscoped.count, AuditEvent.unscoped.count, KioskRelease.unscoped.count ]
  def save_draft(document) = with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(document) }
  def entry(json) = json.dig("types", visitor_type.public_id)

  it "(a) preview appelée 3 fois n'écrit rien : ni version, ni journal, ni publication" do
    save_draft(shorter)
    before = counts
    3.times { described_class.preview(site_tenant) }
    expect(counts).to eq(before)
  end

  it "(b) brouillon inchangé : preview == part de la dernière publication, à l'identique ; changé : version nil et empreinte du brouillon" do
    release = KioskPublication.publish!(site_tenant, author: nil)
    expect(described_class.preview(site_tenant)).to eq(release.part(:journeys))
    expect(JSON.generate(described_class.preview(site_tenant))).to eq(JSON.generate(release.part(:journeys)))

    draft = save_draft(shorter)
    before = counts
    preview = described_class.preview(site_tenant)
    expect(entry(preview)).to eq({ "version" => nil, "sha256" => draft.sha256 }.merge(shown))
    expect(preview).not_to eq(release.part(:journeys))
    expect(counts).to eq(before)
  end

  it "(c) brouillon impossible : preview ne lève pas et n'écrit rien ; check rend le message du type" do
    save_draft(shorter)
    with_tenant(acme) { JourneyVersion.drafts.where(visitor_type_id: visitor_type.id).update_all(document: impossible) } # écrit hors validation
    before = counts
    expect { described_class.preview(site_tenant) }.not_to raise_error
    expect(entry(described_class.preview(site_tenant))["version"]).to be_nil
    messages = described_class.check(site_tenant)
    expect(messages).to include(a_string_including(visitor_type.name))
    expect(counts).to eq(before)
  end

  it "(d) freeze! fige seulement à la publication : la version créée est celle que preview annonçait" do
    draft = save_draft(shorter)
    expect(with_tenant(acme) { JourneyVersion.frozen_versions.where(visitor_type_id: visitor_type.id).count }).to eq(0)
    announced = entry(described_class.preview(site_tenant))

    release = KioskPublication.publish!(site_tenant, author: nil)
    frozen = with_tenant(acme) { JourneyVersion.latest_frozen_for(visitor_type) }
    expect(frozen.sha256).to eq(announced["sha256"]).and(eq(draft.sha256))
    expect(entry(release.part(:journeys))).to eq({ "version" => frozen.public_id, "sha256" => frozen.sha256 }.merge(shown))
    expect(described_class.preview(site_tenant)).to eq(release.part(:journeys))
    expect(described_class.method(:snapshot).call(site_tenant)).to eq(release.part(:journeys)) # alias de freeze! pour publish! du socle
    expect(with_tenant(acme) { JourneyVersion.frozen_versions.where(visitor_type_id: visitor_type.id).count }).to eq(1)
  end

  it "check_snapshot relit une part figée avec les champs actuels du type" do
    with_tenant(acme) { create(:form_field, visitor_type: visitor_type, key: "hauteur", kind: "boolean") }
    save_draft(Journey::Legacy.document_for(%w[identity host form photo summary], [ { "skip" => "photo", "field" => "hauteur", "equals" => true } ]))
    part = KioskPublication.publish!(site_tenant, author: nil).part(:journeys)
    with_tenant(acme) do
      expect(described_class.check_snapshot(part)).to eq([])
      visitor_type.form_fields.find_by!(key: "hauteur").update!(kind: "text")
      expect(described_class.check_snapshot(part)).to include(a_string_including(visitor_type.name))
    end
  end
end
