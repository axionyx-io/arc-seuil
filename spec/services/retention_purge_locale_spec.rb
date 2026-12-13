# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261128210000_add_anonymized_at_to_visitors")
require Rails.root.join("db/migrate/20261128235000_clear_locale_of_anonymized_visitors")

# Exigences couvertes : RGPD-02, RGPD-04, ADM-13, ADM-12
# G5 finale du 28/11 : la langue mémorisée du visiteur (visitors.locale) et celle de ses participations
# (visit_visitors.locale), ajoutées par ADM-13, sont des préférences personnelles : l'anonymisation par la purge et
# l'effacement à la demande les vident ; un visiteur qui n'est pas anonymisé garde les siennes.
# Langue du visiteur à l'anonymisation.
RSpec.describe RetentionPurge, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }

  around do |example|
    verbose = ActiveRecord::Migration.verbose
    ActiveRecord::Migration.verbose = false
    example.run
  ensure
    ActiveRecord::Migration.verbose = verbose
  end

  def signed_participation(last_name, at:, locale: "de")
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Paula", last_name: last_name, email: "#{last_name.downcase}@ex.ch", locale: locale)
      visit = create(:visit, site: hall, scheduled_at: at, status: "left")
      participation = create(:visit_visitor, visit: visit, visitor: visitor, status: "left", locale: locale)
      check_in = create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: at, left_at: at + 1.hour)
      create(:signature, visitor: visitor, check_in: check_in, policy: Policy.first || create(:policy))
      visitor.update_columns(updated_at: at) # rubocop:disable Rails/SkipsModelValidations
      [ visitor, participation ]
    end
  end

  def locales(visitor, participation)
    with_tenant(acme) { [ Visitor.find(visitor.id).locale, VisitVisitor.find(participation.id).locale ] }
  end

  it "vide la langue de la fiche et de la participation anonymisées par la purge, garde celle d'un visiteur récent" do
    gone, gone_participation = signed_participation("Ancienne", at: 200.days.ago)
    kept, kept_participation = signed_participation("Recente", at: 2.days.ago, locale: "en")
    with_tenant(acme) do
      RetentionRule.install_defaults!(acme)
      RetentionRule.find_by!(data_type: "visits").update!(days: 90)
      described_class.new.run!
    end
    expect(with_tenant(acme) { Visitor.find(gone.id).anonymized_at }).to be_present
    expect(locales(gone, gone_participation)).to eq([ nil, nil ])
    expect(locales(kept, kept_participation)).to eq(%w[en en])
  end

  it "vide la langue à l'effacement à la demande (RGPD-04, DataSubject passe par anonymize_visitor!)" do
    marie, participation = signed_participation("Effacee", at: 3.days.ago)
    with_tenant(acme) { DataSubject.new(marie).erase! }
    expect(with_tenant(acme) { Visitor.find(marie.id).last_name }).to eq(described_class::ANONYMOUS)
    expect(locales(marie, participation)).to eq([ nil, nil ])
  end

  it "marque une fiche purgée avant la migration 210000 quelle que soit sa langue (critère sans locale)" do
    visitor = with_tenant(acme) do
      create(:visitor, first_name: "Paula", last_name: "Ancienne", email: "p@ex.ch", locale: "de").tap do |v|
        # État d'avant la migration (« — » sans anonymized_at), que la validation du nom refuse depuis le 11/12 : en colonnes.
        v.update!(first_name: nil, company: nil, email: nil, phone: nil, custom_fields: nil, owner_user_id: nil)
        v.update_columns(last_name: described_class::ANONYMOUS, anonymized_at: nil) # rubocop:disable Rails/SkipsModelValidations
      end
    end
    expect(AddAnonymizedAtToVisitors.new.mark_already_anonymized!).to eq(1)
    expect(with_tenant(acme) { Visitor.find(visitor.id).anonymized_at }).to be_present
  end

  it "vide, par la migration 235000, la langue des fiches et participations déjà anonymisées, et elles seules" do
    gone, gone_participation = signed_participation("Ancienne", at: 200.days.ago)
    kept, kept_participation = signed_participation("Recente", at: 2.days.ago, locale: "en")
    with_tenant(acme) do # état laissé par la purge AVANT ce correctif : anonymisé, langues gardées
      Visitor.find(gone.id).update_columns(first_name: nil, last_name: described_class::ANONYMOUS, email: nil, anonymized_at: 1.day.ago) # rubocop:disable Rails/SkipsModelValidations
      gone_participation.visit.update_columns(anonymized_at: 1.day.ago) # rubocop:disable Rails/SkipsModelValidations
    end
    expect(locales(gone, gone_participation)).to eq(%w[de de])
    expect(ClearLocaleOfAnonymizedVisitors.new.clear_locales!).to eq([ 1, 1 ])
    expect(locales(gone, gone_participation)).to eq([ nil, nil ])
    expect(locales(kept, kept_participation)).to eq(%w[en en])
  end

  it "rejoue la migration 235000 sans erreur ni changement (idempotente), et ne touche rien sans fiche anonymisée" do
    kept, kept_participation = signed_participation("Recente", at: 2.days.ago, locale: "en")
    migration = ClearLocaleOfAnonymizedVisitors.new
    expect(migration.clear_locales!).to eq([ 0, 0 ]) # rien d'anonymisé : rien touché
    expect(locales(kept, kept_participation)).to eq(%w[en en])

    gone, gone_participation = signed_participation("Ancienne", at: 200.days.ago)
    with_tenant(acme) do
      Visitor.find(gone.id).update_columns(first_name: nil, last_name: described_class::ANONYMOUS, email: nil, anonymized_at: 1.day.ago) # rubocop:disable Rails/SkipsModelValidations
    end
    snapshot = -> { without_tenant { [ Visitor.order(:id).pluck(:id, :locale, :updated_at), VisitVisitor.order(:id).pluck(:id, :locale, :updated_at) ] } }
    expect(migration.clear_locales!).to eq([ 1, 1 ])
    after_first = snapshot.call
    expect { migration.migrate(:up) }.not_to raise_error # second passage complet (up), comme un db:migrate rejoué
    expect(snapshot.call).to eq(after_first)
    expect(migration.clear_locales!).to eq([ 0, 0 ])
    expect(locales(gone, gone_participation)).to eq([ nil, nil ])
    expect(locales(kept, kept_participation)).to eq(%w[en en])
  end
end
