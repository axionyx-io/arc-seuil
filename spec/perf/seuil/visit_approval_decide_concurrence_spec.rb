# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-16 (approbation d'une visite). Revue 30e52b7 (MEDIUM, retenu par Axionyx 11h23) : décisions
# simultanées, hors transaction de test (chaque fil a sa connexion, comme les fils Puma) : une seule transition gagne,
# l'autre lève AlreadyDecided ; jamais deux approbations, jamais un refus d'une visite approuvée. Étape « hors
# transaction » de bin/ci (:perf).
RSpec.describe VisitApproval, ".decide! (concurrence)", :perf, :roles do
  self.use_transactional_tests = false

  let(:acme) { create(:tenant, name: "Approbation #{SecureRandom.hex(3)}", slug: "approbation-#{SecureRandom.hex(4)}") }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:approver) do
    ActsAsTenant.with_tenant(acme) do
      Seuil::Permissions.install_built_in_roles!
      create(:user).tap { |u| create(:role_assignment, user: u, role: Role.built_in.find_by!(key: "admin")) }
    end
  end
  let(:visit) do
    ActsAsTenant.with_tenant(acme) do
      type = create(:visitor_type, requires_approval: true)
      create(:visit, site: site, visitor_type: type, status: VisitApproval::STATUS, host_user: create(:user))
    end
  end

  def race(actions)
    gate = Queue.new
    results = Queue.new
    workers = actions.map do |action|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ActsAsTenant.with_tenant(acme) do
            gate.pop
            described_class.public_send(action, Visit.find(visit.id), approver)
            results << action
          rescue VisitApproval::AlreadyDecided
            results << :already_decided
          end
        end
      end
    end
    sleep 0.05
    actions.size.times { gate << true }
    workers.each(&:join)
    Array.new(results.size) { results.pop }
  end

  it "deux approbations simultanées : une seule gagne, une seule approbation journalisée" do
    expect(race(%i[approve! approve!])).to contain_exactly(:approve!, :already_decided)
    ActsAsTenant.with_tenant(acme) do
      expect(visit.reload.status).to eq("expected")
      expect(AuditEvent.where(action: "visit.approved", subject_id: visit.id).count).to eq(1)
    end
  end

  it "approuver et refuser en même temps : un seul état, et un refus annoncé seulement s'il a gagné" do
    outcomes = race(%i[approve! refuse!])
    expect(outcomes).to include(:already_decided)
    ActsAsTenant.with_tenant(acme) do
      refused = Notification.where(template: "host_mailer.visit_refused", visit_id: visit.id).count
      expect([ visit.reload.status, refused ]).to eq(outcomes.include?(:refuse!) ? [ "cancelled", 1 ] : [ "expected", 0 ])
    end
  end
end
