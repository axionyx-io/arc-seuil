# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-14, V2-17 F (premier affichage, profil perf du 08/12). Lot après livraison (Axionyx 09/12
# 09h26) : KioskConfiguration#unlisted_type relisait Listing.items (tous les types et leurs champs) pour savoir si UN type
# est proposé. Listing.listed? répond pareil dans chaque cas, sans lire la table des types.
RSpec.describe Journey::Listing do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:types) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.order(:id).to_a } }

  def publish! = KioskPublication.publish!(site_tenant, author: nil)

  def expect_same_answer(list)
    with_tenant(acme) do
      listed = described_class.items(site_tenant).map { |item| item.type.id }
      list.map(&:reload).each do |type|
        expect(described_class.listed?(type, site_tenant)).to eq(listed.include?(type.id)), type.key
      end
    end
  end

  def type_reads
    count = 0
    callback = ->(*, payload) { count += 1 if payload[:sql].match?(/FROM `(visitor_types|form_fields)`/) }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    count
  end

  it "même réponse que items : sans publication, publié, créé puis retiré après la publication, en aperçu", :frozen_clock do
    expect_same_answer(types)
    with_tenant(acme) { types.first.retire! }
    expect_same_answer(types) # sans publication : les types actifs
    publish!
    added = with_tenant(acme) { create(:visitor_type, key: "auditor", name_i18n: { "fr" => "Auditeur" }) }
    with_tenant(acme) { types.second.retire! }
    expect_same_answer(types + [ added ]) # publiés : ceux de la part, retirés depuis compris, créés depuis exclus
    Current.set(preview: true) { expect_same_answer(types + [ added ]) }
  end

  it "unlisted_type ne relit ni les types ni leurs champs pour un type proposé (nil), et sert un type retiré", :frozen_clock do
    types # installés AVANT la publication
    publish!
    type = with_tenant(acme) { described_class.items(site_tenant).first.type.reload }
    expect(types.map(&:id)).to include(type.id)
    configuration = KioskConfiguration.new(site_tenant)
    reads = type_reads { expect(configuration.unlisted_type(type)).to be_nil }
    expect(reads).to eq(0)
    with_tenant(acme) { type.retire! }
    publish!
    expect(configuration.unlisted_type(type.reload)).to include(public_id: type.public_id)
  end
end
