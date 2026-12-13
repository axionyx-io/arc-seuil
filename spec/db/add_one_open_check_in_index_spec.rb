# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261128220000_add_one_open_check_in_index").to_s

# Exigences couvertes : URG-01, REC-05, SECU-06 (G5 finale d'Axionyx du 28/11 22h49, règle 5). La migration ferme les
# passages ouverts en double AVANT de créer l'index unique. La garde d'avant jugeait l'état EN MÉMOIRE (left_at déjà
# assigné quand update! échouait) : un doublon pouvait rester ouvert et la création de l'index échouer. La clôture se
# fait désormais EN BASE (mise à jour conditionnelle, sans validation du modèle), avec sa ligne d'audit ; une
# contre-vérification en base arrête la migration avant l'index s'il restait un doublon.
RSpec.describe AddOneOpenCheckInIndex do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:migration) { described_class.new.tap { |m| m.verbose = false } }

  def open_check_in(**attrs)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie")
      create(:check_in, visit: create(:visit, site: site, status: "arrived"), site: site, visitor: visitor, arrived_at: 2.hours.ago, **attrs)
    end
  end

  def closures = with_tenant(acme) { AuditEvent.where(action: "check_in.left").map(&:after_data) }

  it "ferme en base un doublon que le modèle refuserait d'enregistrer (ligne ancienne invalide), avec sa ligne d'audit" do
    kept = open_check_in
    duplicate = open_check_in
    with_tenant(acme) { duplicate.update_columns(origin: "ancienne") } # rubocop:disable Rails/SkipsModelValidations
    expect(with_tenant(acme) { duplicate.reload.valid? }).to be(false) # update! échouait ici
    expect(with_tenant(acme) { migration.send(:close_duplicate!, duplicate, kept) }).to be(true)
    row = CheckIn.connection.select_one("SELECT left_at, arrived_at, departure_origin FROM check_ins WHERE id = #{duplicate.id}")
    expect([ row["left_at"], row["departure_origin"] ]).to eq([ row["arrived_at"], "duplicate" ])
    expect(closures).to eq([ { "origin" => "duplicate", "kept" => kept.public_id } ])
  end

  it "ne ferme pas deux fois un passage déjà fermé en base, même si l'objet en mémoire le croit ouvert" do
    kept = open_check_in
    stale = open_check_in
    with_tenant(acme) { CheckIn.where(id: stale.id).update_all(left_at: 1.hour.ago, departure_origin: "desk") } # rubocop:disable Rails/SkipsModelValidations
    expect(stale.left_at).to be_nil # état en mémoire périmé : la garde d'avant le croyait ouvert
    expect(with_tenant(acme) { migration.send(:close_duplicate!, stale, kept) }).to be(false)
    expect(with_tenant(acme) { stale.reload.departure_origin }).to eq("desk")
    expect(closures).to be_empty
  end

  it "s'arrête avant l'index s'il restait un doublon ouvert en base" do
    allow(migration).to receive(:select_value).and_return(1)
    expect { migration.send(:ensure_no_open_duplicates!) }.to raise_error(RuntimeError, /index non créé/)
  end
end
