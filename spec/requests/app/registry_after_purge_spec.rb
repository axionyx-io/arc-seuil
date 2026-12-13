# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-02, REC-01, VIS-08
# Audit neutre du 26/11 (ROUGE RGPD-02) : après « Purger maintenant », 8 visites dites « anonymisées (liées à une
# signature) » montraient encore au registre le nom, l'entreprise et l'hôte. Ce que l'écran reçoit est relu ici, pas
# les compteurs de la purge.
RSpec.describe "Registre et fiche d'une visite signée après la purge (RGPD-02)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }
  let(:host_user) { create(:user, login: "hote.purge", name: "Hélène Hôte") }
  let(:old_day) { 200.days.ago }

  def signed_visit(visitor, at:)
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: at, status: "left", host_user: host_user)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "left")
      check_in = create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: at, left_at: at + 1.hour)
      create(:signature, visitor: visitor, check_in: check_in, policy: create(:policy))
      visit
    end
  end

  def visitor(last_name)
    with_tenant(acme) do
      create(:visitor, first_name: "Paula", last_name: last_name, company: "Société #{last_name}", email: "#{I18n.transliterate(last_name).downcase}@ex.ch")
        .tap { |v| v.update_columns(updated_at: old_day) } # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def purge!
    with_tenant(acme) do
      RetentionRule.install_defaults!(acme)
      RetentionRule.find_by!(data_type: "visits").update!(days: 90)
      RetentionPurge.new.run!
    end
  end

  def registry(day)
    get "/app/registry", params: { site: hall.public_id, date: day.in_time_zone(hall.zone).to_date.iso8601 }, as: :json
    expect(response).to have_http_status(:ok)
    response.parsed_body["rows"]
  end

  before { map_groups!(acme) }

  it "ne montre plus ni le visiteur, ni l'entreprise, ni l'hôte d'une visite signée purgée" do
    old_visit = signed_visit(visitor("Ancienne"), at: old_day)
    purge!
    sign_in("a.martin")

    rows = registry(old_day)
    expect(rows.size).to eq(1) # la visite reste (preuve de signature, ADR-0025 A.2)
    expect(rows.first.values_at("visitor", "company", "host")).to eq([ "—", nil, "—" ])
    expect(response.body).not_to include("Ancienne", "Paula", "Hélène")

    get "/app/visits/#{old_visit.public_id}", as: :json
    expect(response.body).not_to include("Ancienne", "Paula", "Hélène")
    # Le visiteur lui-même est anonymisé en base (plus aucune visite non purgée).
    expect(with_tenant(acme) { Visitor.where(last_name: "Ancienne").count }).to eq(0)
  end

  it "masque la visite purgée même si la même personne revient : sa visite récente reste nominative" do
    person = visitor("Fidèle")
    signed_visit(person, at: old_day)
    signed_visit(person, at: 2.days.ago)
    purge!
    sign_in("a.martin")

    expect(registry(old_day).first.values_at("visitor", "company", "host")).to eq([ "—", nil, "—" ])
    expect(registry(2.days.ago).first.values_at("visitor", "host")).to eq([ "Paula Fidèle", "Hélène Hôte" ])
  end
end
