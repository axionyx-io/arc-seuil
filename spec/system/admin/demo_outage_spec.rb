# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-02, REC-05, REC-06, DISP-02
# Simulation démo, consigne d'Axionyx du 27/11 : de l'écran Intégrations (mode démonstration) à la file de reprise des
# badges visible dans « Sur site », puis au rétablissement qui émet le badge (simulation). Jobs exécutés dans l'exemple.
RSpec.describe "Démonstration : panne simulée du contrôle d'accès, de l'écran à la reprise du badge", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let!(:check_in) do
    with_tenant(acme) do
      visit = create(:visit, site: site, status: "arrived", scheduled_at: Time.current)
      create(:check_in, visit: visit, site: site)
    end
  end

  before do
    map_groups!(acme)
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true, default_access_profile: "batiment").to_h)
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    Seuil::Demo.reset!
  end

  after do
    Seuil::Demo.reset!
    SolidQueue::Job.where(class_name: "BadgeSyncJob", finished_at: nil).delete_all
  end

  def run_badge_job = with_tenant(acme) { BadgeLifecycle.sync!(Badge.sole.reload) }

  it "met le badge en file de reprise pendant la panne simulée, puis l'émet au rétablissement" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/integrations"
    within("[data-testid='demo-outage'] [data-outage='access_control']") do
      click_button "Simuler la panne"
      expect(page).to have_css("[data-down='true']", text: "En panne simulée")
    end
    with_tenant(acme) { BadgeLifecycle.issue!(check_in, trigger: "manual") }
    run_badge_job

    visit "/app#/presence"
    expect(page).to have_css("[data-testid='badge-state'][data-state='failed']", text: "Échec, nouvel essai prévu (simulation)")

    visit "/app#/admin/integrations"
    within("[data-testid='demo-outage'] [data-outage='access_control']") do
      expect(page).to have_css("[data-testid='badges-queued']", text: "Badges en file de reprise : 1")
      click_button "Rétablir et reprendre maintenant"
    end
    expect(page).to have_css("[data-testid='demo-outage-notice']", text: "badges remis en émission : 1 (simulation)")
    # Tour du CDC du 28/11 (lot B, B3) : plus de compteur périmé ; l'écran relit l'état jusqu'à la file vide.
    expect(page).to have_css("[data-outage='access_control'] [data-down='false']", text: "En service")
      .and have_css("[data-testid='badges-queued']", text: "Badges en cours d'émission : 1")
    expect_accessible("intégrations, panne simulée")
    run_badge_job
    expect(page).to have_css("[data-testid='badges-queued']", text: "Badges en file de reprise : 0", wait: 10)
      .and have_css("[data-testid='demo-outage-notice']", text: "Rétabli : 1 badge émis (simulation).")
      .and have_css("[data-testid='access-control-activity']", text: "Contrôle d'accès (simulation) : dernier badge émis :")

    visit "/app#/presence"
    expect(page).to have_css("[data-testid='badge-state'][data-state='issued']", text: "Actif (simulation)")
  end
end
