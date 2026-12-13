# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261128210000_add_anonymized_at_to_visitors")

# Exigences couvertes : RGPD-02, VIS-10, ADM-12
# Observation du contrôle qualité du 28/11 : la migration marque les fiches DÉJÀ anonymisées par la purge (ou
# l'effacement) avant elle, au critère exact de RetentionPurge#anonymize_visitor! (prénom, entreprise, e-mail, téléphone,
# champs libres et carnet personnel nuls, nom « — »), et elles seules : jamais un visiteur en écriture non latine (nom
# normalisé vide lui aussi), jamais une fiche nommée « — » qui garde une donnée.
RSpec.describe AddAnonymizedAtToVisitors do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  around do |example|
    verbose = ActiveRecord::Migration.verbose
    ActiveRecord::Migration.verbose = false
    example.run
  ensure
    ActiveRecord::Migration.verbose = verbose
  end

  # État laissé par la purge avant la migration (retention_purge.rb, anonymize_visitor!), sans la marque.
  def purged_before_migration(tenant, at:)
    with_tenant(tenant) do
      visitor = create(:visitor, first_name: "Paula", last_name: "Ancienne", company: "Société", email: "p@ex.ch", phone: "+41 21 000 00 00",
                                 custom_fields: { "badge" => "7" }, owner_user: create(:user))
      # État d'avant la migration (« — » sans anonymized_at) : écrit sans validation, que le nom sans lettre ne passe
      # plus depuis le lot du 11/12 hors d'une anonymisation datée.
      visitor.update!(first_name: nil, company: nil, email: nil, phone: nil, custom_fields: nil, owner_user_id: nil)
      visitor.update_columns(last_name: RetentionPurge::ANONYMOUS, anonymized_at: nil, updated_at: at) # rubocop:disable Rails/SkipsModelValidations
      visitor
    end
  end

  it "marque les fiches purgées avant elle, de toute entité, à la date de leur anonymisation, et elles seules" do
    purged = purged_before_migration(acme, at: Time.zone.parse("2026-11-20 03:00"))
    purged_globex = purged_before_migration(globex, at: Time.zone.parse("2026-11-21 03:00"))
    normal, non_latin, dash_with_email = with_tenant(acme) do
      [ create(:visitor, first_name: "Marie", last_name: "Curie"),
        create(:visitor, first_name: nil, last_name: "王", company: nil, email: nil, phone: nil), # nom non latin, jamais anonyme
        create(:visitor, first_name: nil, last_name: "Tiret", email: "tiret@ex.ch").tap { |v| v.update_columns(last_name: RetentionPurge::ANONYMOUS) } ] # rubocop:disable Rails/SkipsModelValidations
    end

    expect(described_class.new.mark_already_anonymized!).to eq(2)

    marks = without_tenant { Visitor.where(id: [ purged, purged_globex, normal, non_latin, dash_with_email ].map(&:id)).pluck(:id, :anonymized_at).to_h }
    expect(marks).to eq(purged.id => Time.zone.parse("2026-11-20 03:00"), purged_globex.id => Time.zone.parse("2026-11-21 03:00"),
                        normal.id => nil, non_latin.id => nil, dash_with_email.id => nil)
    expect(described_class.new.mark_already_anonymized!).to eq(0) # relançable, rien de plus
  end
end
