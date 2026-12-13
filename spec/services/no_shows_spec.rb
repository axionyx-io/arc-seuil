# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-01 (statut « absent » au registre), STA-01, INT-08 (webhook « visit.updated » à l'absence). Revue du 12/11 (T6) : « absent » n'était jamais
# attribué. Passage en fin de journée du site seulement, groupe partiellement venu, liens révoqués, idempotence,
# rattrapage, autre entité intacte, audit sans nom, statistiques.
RSpec.describe NoShows, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme, globex ]) }

  def expected_visit(tenant, at, people: 1)
    with_tenant(tenant) do
      visit = create(:visit, site: hall, status: "expected", scheduled_at: at)
      Array.new(people) { create(:visit_visitor, visit: visit, visitor: create(:visitor), status: "expected") }
      visit
    end
  end

  def run(now) = with_tenant(acme) { described_class.mark!(now: now) }

  it "attend la fin de la journée du site, puis marque visite et participants « absents », une seule fois" do
    visit = expected_visit(acme, zone.local(2026, 11, 12, 10, 0))
    link = with_tenant(acme) { VisitLink.issue!(visit: visit, visitor: visit.visit_visitors.first.visitor, purpose: "sign").first }
    expect(run(zone.local(2026, 11, 12, 23, 50))).to eq({}) # même jour, même tard : un retard n'est pas une absence
    expect(run(zone.local(2026, 11, 13, 0, 10))).to eq(hall => 1)
    with_tenant(acme) do
      expect([ visit.reload.status, visit.visit_visitors.pluck(:status) ]).to eq([ "no_show", [ "no_show" ] ])
      expect(link.reload.revoked_at).to be_present
    end
    expect(run(zone.local(2026, 11, 13, 0, 25))).to eq({})
    event = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "visit.no_show" }
    expect(event.after_data).to eq("participations" => 1, "days" => 1)
  end

  it "ne marque que les absents d'un groupe venu en partie, rattrape les jours anciens et laisse l'autre entité" do
    group = expected_visit(acme, zone.local(2026, 11, 3, 14, 0), people: 2)
    with_tenant(acme) do
      group.update!(status: "arrived")
      group.visit_visitors.first.update!(status: "left")
    end
    of_globex = expected_visit(globex, zone.local(2026, 11, 3, 9, 0))
    cancelled = expected_visit(acme, zone.local(2026, 11, 3, 9, 0)).tap { |v| with_tenant(acme) { v.update!(status: "cancelled") } }
    run(zone.local(2026, 11, 12, 8, 0))
    with_tenant(acme) do
      expect([ group.reload.status, group.visit_visitors.order(:id).pluck(:status) ]).to eq([ "arrived", %w[left no_show] ])
      expect(cancelled.reload.status).to eq("cancelled")
    end
    expect(with_tenant(globex) { of_globex.reload.status }).to eq("expected")
  end

  it "compte les absents dans les statistiques, y compris d'une journée déjà agrégée" do
    expected_visit(acme, zone.local(2026, 11, 3, 10, 0))
    travel_to(zone.local(2026, 11, 12, 8, 0)) do
      with_tenant(acme) { Statistics.store!(Date.new(2026, 11, 3)) }
      run(Time.current)
      with_tenant(acme) { expect(DailyStat.where(day: Date.new(2026, 11, 3)).sum(:no_shows)).to eq(1) }
    end
  end

  it "passe par chaque entité active depuis la tâche planifiée" do
    of_globex = expected_visit(globex, zone.local(2026, 11, 3, 9, 0))
    NoShowJob.perform_now(now: zone.local(2026, 11, 12, 8, 0))
    expect(with_tenant(globex) { of_globex.reload.status }).to eq("no_show")
  end

  it "émet visit.updated pour chaque visite passée « absent », une fois (INT-08)" do
    allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ])
    with_tenant(acme) { WebhookEndpoint.create!(url: "https://hooks.acme.example/seuil", secret: "s", events: [ "visit.updated" ]) }
    visit = expected_visit(acme, zone.local(2026, 11, 12, 10, 0))
    run(zone.local(2026, 11, 13, 0, 10))
    run(zone.local(2026, 11, 13, 0, 25))
    deliveries = with_tenant(acme) { WebhookDelivery.where(event: "visit.updated").to_a }
    expect(deliveries.map { |d| d.payload.dig("data", "visit", "id") }).to eq([ visit.public_id ])
    expect(deliveries.sole.payload.dig("data", "visit", "status")).to eq("no_show")
  end
end
