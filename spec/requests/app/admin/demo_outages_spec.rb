# frozen_string_literal: true

require "rails_helper"
require "mail"

# Exigences couvertes : INT-02, REC-05, REC-06, DISP-02, INT-03
# Simulation démo, consigne d'Axionyx du 27/11 (« tout ce qu'on ne peut pas faire pour l'instant, on le simule ») : sur
# l'instance de démonstration SEULEMENT, l'administrateur met en panne simulée le contrôle d'accès simulé (ou la
# messagerie) depuis l'écran Intégrations. Les émissions de badge passent dans la file de reprise existante
# (BadgeLifecycle), présents et liste d'urgence restent servis ; « Rétablir » relance la reprise aussitôt et les badges
# passent « émis » (simulation). Hors démonstration : introuvable, et la panne n'a aucun effet.
RSpec.describe "Panne simulée d'une intégration (démonstration)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:check_in) do
    with_tenant(acme) do
      visit = create(:visit, site: site, status: "arrived", scheduled_at: Time.current)
      create(:check_in, visit: visit, site: site)
    end
  end

  before do
    map_groups!(acme)
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true, default_access_profile: "batiment").to_h)
    Seuil::Demo.reset!
  end

  after do
    Seuil::Demo.reset!
    SolidQueue::Job.where(class_name: %w[BadgeSyncJob NotificationDeliveryJob], finished_at: nil).delete_all
  end

  def demo!(on = true) = allow(Seuil::Demo).to receive(:enabled?).and_return(on)

  def outage!(domain, down)
    patch "/app/admin/demo_outage", params: { domain: domain, down: down }, as: :json
  end

  def failed_badge!
    demo!
    sign_in("b.keller")
    outage!("access_control", true)
    expect(response).to have_http_status(:ok), response.body
    badge = with_tenant(acme) { BadgeLifecycle.issue!(check_in, trigger: "manual") }
    with_tenant(acme) { BadgeLifecycle.sync!(badge.reload) }
    badge.reload
  end

  it "met le badge en file de reprise pendant la panne, et sert présents et liste d'urgence" do
    badge = failed_badge!
    expect(badge).to have_attributes(sync_state: "failed", sync_error: "Unavailable", attempts: 1)
    expect(badge.next_attempt_at).to be > Time.current
    get "/app/presence", params: { site: site.public_id }, as: :json
    expect(response.parsed_body["rows"].first["badge"]).to include("state" => "failed", "simulated" => true)
    get "/app/emergency", params: { site: site.public_id }, as: :json
    expect([ response.status, response.body.include?(check_in.visitor.last_name) ]).to eq([ 200, true ])
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body).to include("demo_outages" => include("access_control" => true), "access_control" => include("failing" => 1))
  end

  it "relance la file au rétablissement : le badge est émis en simulation, panne et rétablissement journalisés" do
    badge = failed_badge!
    outage!("access_control", false)
    expect(response.parsed_body).to include("resumed" => 1, "demo_outages" => include("access_control" => false))
    expect(badge.reload.next_attempt_at).to be <= Time.current
    with_tenant(acme) { BadgeLifecycle.sync!(badge.reload) }
    expect(badge.reload).to have_attributes(sync_state: "issued", adapter: "fake")
    actions = CrossTenant::AuditTrail.events_for(acme).map(&:action)
    expect(actions).to include("demo.outage_started", "demo.outage_ended", "badge.failed", "badge.issued")
  end

  it "retient les e-mails en attente pendant la panne de la messagerie, puis les remet" do
    demo!
    sign_in("b.keller")
    outage!("messaging", true)
    expect(response).to have_http_status(:ok), response.body
    notification = with_tenant(acme) do
      create(:notification, template: "admin_mailer.directory_sync_aborted", recipient: "admin@acme.example")
    end
    params = { tenant: acme, deactivations: 3, active: 10 }
    with_tenant(acme) { NotificationDeliveryJob.new(notification, "AdminMailer", "directory_sync_aborted", params).perform_now }
    expect(notification.reload).to have_attributes(status: "queued", error: "DemoOutage")
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body["demo_queued_emails"]).to eq(1)
    outage!("messaging", false)
    with_tenant(acme) { NotificationDeliveryJob.new(notification, "AdminMailer", "directory_sync_aborted", params).perform_now }
    expect(notification.reload).to have_attributes(status: "sent", error: nil)
  end

  it "est introuvable hors démonstration, refuse un domaine inconnu et le rôle d'accueil, et une panne restée réglée n'a plus d'effet" do
    demo!
    sign_in("b.keller")
    outage!("directory", true)
    expect(response).to have_http_status(:unprocessable_content)
    outage!("access_control", true)
    expect(response).to have_http_status(:ok)
    delete "/app/session"
    sign_in("a.martin")
    outage!("access_control", false)
    expect(response).to have_http_status(:forbidden)
    delete "/app/session"

    demo!(false)
    Seuil::Demo.reset!
    sign_in("b.keller")
    outage!("access_control", false)
    expect(response).to have_http_status(:not_found)
    get "/app/admin/integrations", as: :json
    expect(response.parsed_body).not_to have_key("demo_outages")
    expect(DemoOutage.active?(:access_control, tenant: acme)).to be(false)
    badge = with_tenant(acme) { BadgeLifecycle.issue!(check_in, trigger: "manual") }
    with_tenant(acme) { BadgeLifecycle.sync!(badge.reload) }
    expect(badge.reload.sync_state).to eq("issued")
  end
end
