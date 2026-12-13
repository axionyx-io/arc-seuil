# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-08 (départ automatique à une heure paramétrable, rapport à la réception). Revue du 12/11
# (T3) : le réglage « Départ automatique à » s'enregistrait sans effet. Départ à l'heure RÉGLÉE (fuseau du site), par le
# chemin normal (participation et visite « partie », audit, badge retiré), une seule fois, rattrapage d'un soir manqué ;
# rapport e-mail aux personnes qui voient les présents, sans nom ; l'autre entité et les sites sans réglage intacts.
RSpec.describe AutoCheckout, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme, globex ], auto_checkout_at: "20:00") }
  let(:plant) { create(:site, name: "Atelier", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before do # une réceptionniste d'Acme : destinataire du rapport
    user = create(:user, login: "a.martin", email: "a.martin@acme.example")
    with_tenant(acme) { RoleAssignment.create!(user: user, role: Role.built_in.find_by!(key: "reception"), source: "manual") }
  end

  def present(tenant, site, at)
    with_tenant(tenant) do
      visit = create(:visit, site: site, status: "arrived", scheduled_at: at)
      visitor = create(:visitor)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: at)
    end
  end

  def run(now) = with_tenant(acme) { described_class.run!(now: now) }

  it "fait partir à l'heure réglée, par le chemin normal, une seule fois, et prévient la réception sans nom" do
    check_in = present(acme, hall, zone.local(2026, 11, 12, 14, 0))
    badge = with_tenant(acme) { create(:badge, check_in: check_in, sync_state: "issued", issued_at: check_in.arrived_at) }
    expect(run(zone.local(2026, 11, 12, 19, 59))).to eq({})
    expect(run(zone.local(2026, 11, 12, 20, 7))).to eq(hall => 1)
    with_tenant(acme) do
      check_in.reload
      expect([ check_in.left_at, check_in.departure_origin ]).to eq([ zone.local(2026, 11, 12, 20, 0), "auto" ])
      expect([ check_in.visit.status, VisitVisitor.find_by!(visit: check_in.visit).status ]).to eq(%w[left left])
      expect(badge.reload.revoke_requested_at).to be_present
      expect(Notification.where(template: "reception_mailer.auto_departures").pluck(:recipient)).to eq([ "a.martin@acme.example" ])
    end
    expect(CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "check_in.left" }.after_data).to include("origin" => "auto")
    expect(run(zone.local(2026, 11, 12, 20, 12))).to eq({}) # passage suivant : rien à refaire, aucun second e-mail
  end

  it "rattrape un soir manqué à l'heure réglée de ce jour-là, et attend le lendemain pour une arrivée après l'heure" do
    forgotten = present(acme, hall, zone.local(2026, 11, 10, 9, 30))
    late = present(acme, hall, zone.local(2026, 11, 12, 20, 30))
    run(zone.local(2026, 11, 12, 21, 0))
    with_tenant(acme) do
      expect(forgotten.reload.left_at).to eq(zone.local(2026, 11, 10, 20, 0))
      expect(late.reload.left_at).to be_nil
    end
    run(zone.local(2026, 11, 13, 20, 1))
    expect(with_tenant(acme) { late.reload.left_at }).to eq(zone.local(2026, 11, 13, 20, 0))
  end

  it "ne touche ni un site sans réglage ni les visiteurs d'une autre entité du même accueil" do
    on_plant = present(acme, plant, zone.local(2026, 11, 12, 10, 0))
    of_globex = present(globex, hall, zone.local(2026, 11, 12, 10, 0))
    run(zone.local(2026, 11, 12, 23, 0))
    expect(with_tenant(acme) { on_plant.reload.left_at }).to be_nil
    expect(with_tenant(globex) { of_globex.reload.left_at }).to be_nil
  end

  it "passe par chaque entité active depuis la tâche planifiée" do
    of_globex = present(globex, hall, zone.local(2026, 11, 12, 10, 0))
    AutoCheckoutJob.perform_now(now: zone.local(2026, 11, 12, 20, 30))
    expect(with_tenant(globex) { of_globex.reload.departure_origin }).to eq("auto")
  end
end
