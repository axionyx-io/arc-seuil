# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-02, VIS-10, RGPD-04. Lot du 11/12 (Axionyx 14h49, point 3) : reprise des noms normalisés
# vidés par l'ancienne normalisation, visiteurs (nom, nom de famille, entreprise, jetons) et liste de surveillance, dans
# chaque entité ; idempotente ; une fiche latine n'est jamais écrite.
RSpec.describe NameNormalizationBackfill do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  # État d'avant le correctif : valeurs dérivées vides, jetons absents.
  def stale!(record)
    record.update_columns(name_normalized: "", last_name_normalized: nil, company_normalized: nil) if record.is_a?(Visitor) # rubocop:disable Rails/SkipsModelValidations
    record.update_columns(name_normalized: "") unless record.is_a?(Visitor) # rubocop:disable Rails/SkipsModelValidations
    VisitorSearchToken.where(visitor_id: record.id).delete_all if record.is_a?(Visitor)
  end

  def raw(record) = record.class.connection.select_value("SELECT name_normalized FROM #{record.class.table_name} WHERE id = #{record.id}")

  it "recalcule les seules fiches non latines, dans chaque entité, puis ne change plus rien" do
    greek = with_tenant(acme) { create(:visitor, first_name: "Ελένη", last_name: "Παπαδοπούλου", company: "Ωμέγα") }
    banned = with_tenant(globex) { create(:watchlist_entry, first_name: "Мария", last_name: "Иванова", kind: "banned") }
    latin = with_tenant(acme) { create(:visitor, first_name: "Zoë", last_name: "Müller") }
    # « Nguyễn » : l'ancienne règle effaçait « ễ » (« nguy n ») ; repris en « nguyen ».
    extended = with_tenant(acme) do
      create(:visitor, first_name: "Văn", last_name: "Nguyễn", company: nil).tap do |v|
        v.update_columns(name_normalized: "nguy n van", last_name_normalized: "nguy n") # rubocop:disable Rails/SkipsModelValidations
      end
    end
    with_tenant(acme) { stale!(greek) }
    with_tenant(globex) { stale!(banned) }
    latin_before = [ raw(latin), latin.reload.updated_at, with_tenant(acme) { VisitorSearchToken.where(visitor: latin).pluck(:id) } ]

    expect(described_class.run!).to eq("Visitor" => 2, "WatchlistEntry" => 1)
    expect(with_tenant(acme) { extended.reload.name_normalized }).to eq("nguyen van")
    with_tenant(acme) do
      expect(greek.reload).to have_attributes(name_normalized: "παπαδοπουλου ελενη", last_name_normalized: "παπαδοπουλου", company_normalized: "ωμεγα")
      expect(Visitor.search("Ελένη Παπαδοπούλου").to_a).to eq([ greek ])
      expect(Visitor.search_prefix("Παπ").first.to_a).to eq([ greek ]) # jetons reconstruits
      expect([ raw(latin), latin.reload.updated_at, VisitorSearchToken.where(visitor: latin).pluck(:id) ]).to eq(latin_before)
    end
    expect(with_tenant(globex) { banned.reload.name_normalized }).to eq("иванова мария")
    expect(described_class.run!).to eq("Visitor" => 0, "WatchlistEntry" => 0)
  end
end
