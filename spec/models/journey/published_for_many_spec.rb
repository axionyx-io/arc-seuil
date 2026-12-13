# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-14 (parcours servi = parcours publié), V2-17 F (premier affichage de la tablette, E6).
# Journey::Published.for_many : les parcours servis de tous les types en une lecture (part lue une
# fois, versions en une requête). Chaque source est ÉGALE à Published.for(type) : publié, empreinte fausse, type retiré
# (dernière publication qui le cite), entrée sans version (bascule n+1), aucune publication (Legacy).
RSpec.describe Journey::Published do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:types) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.order(:id).to_a } }
  let(:shorter) { Journey::Legacy.document_for(%w[identity host summary], []) }

  def publish!
    KioskPublication.publish!(site_tenant, author: nil)
  end

  def freeze_all!
    with_tenant(acme) do
      types.each do |type|
        JourneyVersion.draft_for(type).save_draft!(shorter)
        JourneyVersion.draft_for(type).freeze!
      end
    end
  end

  def expect_same_as_for(list = types)
    with_tenant(acme) do
      many = described_class.for_many(list.map(&:reload), site_tenant: site_tenant)
      expect(many.keys).to eq(list.map(&:id))
      list.each do |type|
        one = described_class.for(type, site_tenant: site_tenant)
        expect([ many[type.id].document, many[type.id].version ]).to eq([ one.document, one.version ]), type.key
      end
      many
    end
  end

  it "aucune publication : Legacy pour chaque type, égal à for" do
    many = expect_same_as_for
    expect(many.values.map(&:version)).to all(be_nil)
  end

  it "publié : la version figée de chaque type, égale à for" do
    freeze_all!
    publish!
    many = expect_same_as_for
    expect(many.values.map(&:version)).to all(be_a(JourneyVersion))
  end

  it "empreinte fausse pour un type : repli Legacy pour lui seul, comme for" do
    freeze_all!
    publish!
    broken = types.second
    # Versions figées en ajout seul (trigger) : l'empreinte fausse est celle de la part lue.
    allow(KioskPublication).to receive(:part).and_wrap_original do |original, *args, **options|
      original.call(*args, **options)&.deep_dup&.tap { |part| part.dig("types", broken.public_id)&.store("sha256", "0" * 64) }
    end
    many = expect_same_as_for
    expect([ many[broken.id].version, many[types.first.id].version ]).to match([ nil, be_a(JourneyVersion) ])
  end

  # Revue Axionyx fp-m1 : la part d'un type A cite une version figée qui appartient au type B (avec son
  # empreinte) : écartée par for ET par for_many (la version doit être celle du MÊME type), repli Legacy pour A.
  it "version citée pour un type A mais appartenant au type B : écartée par for et for_many, repli Legacy" do
    freeze_all!
    publish!
    a, b = types.first(2)
    other = with_tenant(acme) { JourneyVersion.latest_frozen_for(b) }
    allow(KioskPublication).to receive(:part).and_wrap_original do |original, *args, **options|
      original.call(*args, **options)&.deep_dup&.tap do |part|
        part.dig("types", a.public_id)&.merge!("version" => other.public_id, "sha256" => other.sha256)
      end
    end
    many = expect_same_as_for
    one = with_tenant(acme) { described_class.for(a, site_tenant: site_tenant) }
    expect([ many[a.id].version, one.version, many[b.id].version ]).to eq([ nil, nil, other ])
  end

  it "type retiré après publication : dernière publication qui le cite, comme for" do
    freeze_all!
    publish!
    retired = types.last
    with_tenant(acme) { retired.retire! }
    publish!
    many = expect_same_as_for
    expect(many[retired.id].version).to be_a(JourneyVersion)
  end

  it "entrée sans version (bascule n+1, served_now) : repli Legacy, comme for" do
    allow(Journey::Part).to receive(:freeze!) { |given| Journey::Part.served_now(given) }
    publish!
    many = expect_same_as_for
    expect(many.values.map(&:version)).to all(be_nil)
  end

  it "nombre de requêtes constant : 1 type ou tous les types publiés" do
    freeze_all!
    publish!
    count = lambda do |list|
      with_tenant(acme) do
        list = list.map(&:reload)
        queries = 0
        callback = ->(*, payload) { queries += 1 unless %w[SCHEMA TRANSACTION].include?(payload[:name]) || payload[:cached] }
        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { described_class.for_many(list, site_tenant: site_tenant) }
        queries
      end
    end
    expect(types.size).to be >= 3
    expect(count.call(types)).to eq(count.call([ types.first ]))
  end
end
