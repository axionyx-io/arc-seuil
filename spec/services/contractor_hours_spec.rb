# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-05 (heures de présence des intervenants par entreprise) : agrégat par jour du SITE, site,
# type « intervenant », sans entreprise par défaut et avec l'entreprise chiffrée si l'entité l'active (aucun nom de
# personne ; RGPD-04 : effacée avec la personne), départ automatique compté sans heures, rattrapage
# des seuls jours qui ont des passages, jamais un passage hors conservation (signé et anonymisé) lu à la volée.
RSpec.describe ContractorHours, :midday do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ], time_zone: "America/New_York") }
  let(:host) { create(:user) }
  let(:today) { Time.current.in_time_zone(hall.zone).to_date }

  def at(date, hour, min = 0) = hall.zone.local(date.year, date.month, date.day, hour, min)

  def stay(arrived_at, minutes, company: "Atome SA", key: "contractor", origin: "desk")
    type = VisitorType.find_by(key: key) || VisitorType.install_defaults!.find { |t| t.key == key }
    visitor = create(:visitor, last_name: "Meitner", company: company)
    visit = create(:visit, site: hall, visitor_type: type, host_user: host, scheduled_at: arrived_at, status: "left")
    create(:visit_visitor, visit: visit, visitor: visitor)
    create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: arrived_at,
                      left_at: minutes && arrived_at + minutes.minutes, departure_origin: minutes && origin)
  end

  around { |example| ActsAsTenant.with_tenant(acme) { example.run } }

  it "réglage activé : agrège par jour du site, entreprise sans casse ni espaces, départ automatique et présence ouverte sans heures" do
    acme.update!(contractor_company_stats: true)
    day = today - 3
    stay(at(day, 23, 30), 90) # 04h30 UTC le lendemain : reste au jour local de l'arrivée
    stay(at(day, 8), 60, company: " atome  SA ")
    stay(at(day, 9), 480, origin: "auto")
    stay(at(day, 10), nil)
    stay(at(day, 11), 600, key: "visitor") # pas un intervenant
    expect(described_class.store!(day)).to eq(1)
    stat = ContractorStat.sole
    expect(stat.attributes.slice("day", "company", "stays", "people", "minutes", "open"))
      .to eq("day" => day, "company" => "Atome SA", "stays" => 4, "people" => 4, "minutes" => 150, "open" => 2)
    expect(described_class.store!(day)).to eq(1) # recalcul : remplace, ne double pas
    expect(ContractorStat.count).to eq(1)
  end

  it "par défaut, n'agrège aucune entreprise : totaux par site et type, détail par entreprise seulement à la volée" do
    day = today - 3
    stay(at(day, 9), 60)
    stay(at(day, 10), 30, company: "Jean Dupont Plomberie")
    described_class.store!(day)
    expect(ContractorStat.pluck(:company, :stays, :people, :minutes)).to eq([ [ nil, 2, 2, 90 ] ])
    raw = ContractorStat.connection.select_values("SELECT company FROM contractor_stats").compact
    expect(raw).to be_empty
    report = described_class.report(day, day, sites: [ hall ], today: today)
    expect(report[:companies].map { |c| c.values_at(:company, :hours) }).to eq([ [ "Atome SA", 1.0 ], [ "Jean Dupont Plomberie", 0.5 ] ])
  end

  it "rattrape seulement les jours qui ont des passages d'intervenants, une fois" do
    stay(at(today - 5, 10), 60)
    stay(at(today - 2, 10), 30)
    stay(at(today, 10), 30) # aujourd'hui : jamais agrégé d'avance
    expect(described_class.catch_up!(today: today)).to eq(2)
    expect(ContractorStat.order(:day).pluck(:day)).to eq([ today - 5, today - 2 ])
    expect(described_class.catch_up!(today: today)).to eq(0)
  end

  it "ne lit jamais un passage déjà passé par la purge (signé, gardé anonymisé), mais agrège un jour échu pas encore purgé" do
    RetentionRule.install_defaults!(acme)
    rule = RetentionRule.find_by!(data_type: "visits")
    rule.update!(days: 30)
    old = stay(at(today - 40, 10), 60, company: nil) # ce qu'en laisse la purge
    expect(described_class.intact_from).to be_nil # aucune purge encore : tout est intact, la purge agrégera avant
    rule.update!(last_purge_at: Time.current)
    expect(described_class.catch_up!(today: today)).to eq(0)
    report = described_class.report(today - 60, today, sites: [ hall ], today: today)
    expect(report).to include(companies: [], total_hours: 0.0, intact_from: (Date.current - 30).iso8601)
    expect(CheckIn.exists?(old.id)).to be(true)
  end

  it "réglage activé : efface l'entreprise de la personne effacée (RGPD-04) dans les agrégats, en gardant les heures" do
    acme.update!(contractor_company_stats: true)
    solo = stay(at(today - 3, 10), 120, company: "Jean Dupont Plomberie").visitor
    stay(at(today - 3, 11), 60, company: "Atome SA")
    described_class.store!(today - 3)
    counts = DataSubject.new(Visitor.find(solo.id)).erase!
    expect(counts).to include("contractor_stats_anonymized" => 1)
    expect(ContractorStat.order(:minutes).map { |s| [ s.company, s.minutes ] }).to eq([ [ "Atome SA", 60 ], [ nil, 120 ] ])
    raw = ContractorStat.connection.select_values("SELECT company FROM contractor_stats").compact.join
    expect(ContractorStat.where.not(company: nil).map(&:company)).not_to include(a_string_matching(/Dupont/))
    expect(raw).not_to include("Dupont")
  end
end
