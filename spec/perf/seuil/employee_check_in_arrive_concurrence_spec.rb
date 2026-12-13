# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-02 (présence des employés, liste d'urgence). Deux arrivées simultanées du même employé,
# hors transaction de test (chaque fil a sa connexion, comme deux fils Puma : kiosque et poste d'accueil) : une seule
# présence ouverte (revue review_opt02_audit). Étape « hors transaction » de bin/ci (:perf).
RSpec.describe EmployeeCheckIn, "#arrive! (concurrence)", :perf do
  self.use_transactional_tests = false

  let(:suffix) { SecureRandom.hex(4) }
  # Présence des employés ouverte pour l'entité (V2-1, coupée par défaut) ET pour le site (réglage ci-dessous).
  let(:tenant) { create(:tenant, name: "Présence #{suffix}", slug: "presence-#{suffix}", employee_presence_enabled: true) }
  let(:site) { create(:site, name: "Présence #{suffix}", tenants: [ tenant ]) }
  let(:user) { create(:user, login: "employe-#{suffix}", name: "Ada Employée") }

  before do
    site.site_tenant_for(tenant).update_settings!("employee_presence" => true)
    ActsAsTenant.with_tenant(tenant) { create(:role_assignment, user: user, role: create(:role, :host)) }
  end

  after do
    ActsAsTenant.with_tenant(tenant) { EmployeePresence.where(user: user).delete_all }
  end

  def race(threads)
    gate = Queue.new
    workers = Array.new(threads) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ActsAsTenant.with_tenant(tenant) do
            gate.pop # tous les fils partent ensemble
            described_class.new(site: site, tenant: tenant).arrive!(user, origin: "kiosk")
          end
        end
      end
    end
    Timeout.timeout(5) { Thread.pass until workers.all? { |worker| worker.status == "sleep" } } # tous attendent (état)
    threads.times { gate << true }
    workers.each(&:join)
  end

  it "ne crée qu'une présence ouverte pour quatre arrivées simultanées du même employé, sur 20 tours" do
    20.times { race(4) } # 20 tours sous charge
    open = ActsAsTenant.with_tenant(tenant) { EmployeePresence.open.where(user: user, site: site).count }
    expect(open).to eq(1)
  end
end
