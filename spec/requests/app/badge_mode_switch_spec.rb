# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13 (décision d'Axionyx du 02/12 23h55, défaut du geste réel : « En cours d'émission
# (simulation) » encore affiché en mode « numéro »), REC-05, ADM-10, règle 4. Passer l'entité en mode « numéro » (ou
# « aucun ») ANNULE les émissions Exos en attente (jamais émises), journalisé (badge.cancelled, par passage, sans nom), dans
# la même transaction que le réglage ; « Sur site » ne montre plus aucun état Exos et propose le numéro.
RSpec.describe "Badges : passage en mode « numéro » avec une émission Exos en attente (V2-13)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:check_in) do
    with_tenant(acme) do
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      create(:check_in, visit: visit, site: site, arrived_at: 1.hour.ago)
    end
  end
  let!(:badge) { with_tenant(acme) { Badge.create!(check_in: check_in, access_profile: "batiment", sync_state: "pending", valid_until: 4.hours.from_now, adapter: "fake") } }

  before do
    map_groups!(acme)
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true, default_access_profile: "batiment").to_h)
  end

  after { SolidQueue::Job.where(class_name: "BadgeSyncJob", finished_at: nil).delete_all }

  it "annule l'émission en attente, la journalise, et « Sur site » ne montre plus d'état Exos", :aggregate_failures do
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { badge_mode: "number" } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(with_tenant(acme) { badge.reload.attributes.slice("sync_state", "revoke_reason") }).to eq("sync_state" => "deactivated", "revoke_reason" => "badge_mode")
    event = with_tenant(acme) { AuditEvent.where(action: "badge.cancelled").sole }
    expect([ event.subject_id, event.after_data ]).to eq([ check_in.id, { "reason" => "badge_mode", "adapter" => "fake" } ])
    get "/app/presence", params: { site: site.public_id }, as: :json
    expect(response.parsed_body["rows"].sole).to include("badge" => nil, "badge_number" => nil)
    BadgeExpiryJob.perform_now
    BadgeLifecycle.sync!(badge.reload) # un job déjà en file ne réémet rien
    expect(with_tenant(acme) { badge.reload.external_ref }).to be_nil
  end

  it "garde un badge Exos DÉJÀ émis (retrait au départ ou à l'échéance) et n'annule rien en restant en mode Exos" do
    with_tenant(acme) { badge.update!(sync_state: "issued", external_ref: "EXT-1", issued_at: Time.current) }
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { badge_mode: "number" } }, as: :json
    expect(with_tenant(acme) { badge.reload.sync_state }).to eq("issued")
    expect(with_tenant(acme) { AuditEvent.where(action: "badge.cancelled").count }).to eq(0)
  end
end
