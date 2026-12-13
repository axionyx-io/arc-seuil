# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-01, REC-05, KIO-04, REC-04 (constat d'Axionyx cadré par Axionyx le 28/11 20h35, règle 5).
# Double toucher à la borne, ou borne et poste d'accueil en même temps : quatre arrivées simultanées de la même fiche,
# hors transaction de test (chaque fil a sa connexion, comme des fils Puma), ne font qu'UN passage ouvert ; les autres
# reçoivent ArrivalRecorder::AlreadyPresent (message à la borne), jamais une autre erreur, et rien d'elles ne reste
# (visite, participation annulées avec leur transaction). Étape « hors transaction » de bin/ci (:perf).
RSpec.describe ArrivalRecorder, ".walk_in! (concurrence)", :perf do
  self.use_transactional_tests = false

  let(:suffix) { SecureRandom.hex(4) }
  let(:tenant) { create(:tenant, name: "Passage #{suffix}", slug: "passage-#{suffix}") }
  let(:site) { create(:site, name: "Passage #{suffix}", tenants: [ tenant ]) }
  let(:host) { create(:user, login: "hote-#{suffix}", name: "Hôte Passage") }
  let(:visitor_type) { ActsAsTenant.with_tenant(tenant) { VisitorType.install_defaults!.first } }
  let(:visitor) { ActsAsTenant.with_tenant(tenant) { create(:visitor, first_name: "Marie", last_name: "Curie #{suffix}", email: "marie-#{suffix}@radium.example") } }

  before { [ site, host, visitor_type, visitor ] } # évalués avant les fils (let n'est pas sûr entre fils)

  def race(threads)
    gate = Queue.new
    outcomes = Queue.new
    workers = Array.new(threads) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ActsAsTenant.with_tenant(tenant) do
            gate.pop
            ActiveRecord::Base.transaction do
              described_class.walk_in!(site: site, visitor: Visitor.find(visitor.id), host_user: host, visitor_type: visitor_type, origin: "kiosk")
            end
            outcomes << :created
          rescue ArrivalRecorder::AlreadyPresent
            outcomes << :already_present
          rescue StandardError => e
            outcomes << e.class.name
          end
        end
      end
    end
    Timeout.timeout(5) { Thread.pass until workers.all? { |worker| worker.status == "sleep" } }
    threads.times { gate << true }
    workers.each(&:join)
    Array.new(threads) { outcomes.pop }
  end

  it "n'ouvre qu'un passage pour quatre arrivées simultanées de la même fiche, sur 20 tours" do
    20.times do
      outcomes = race(4)
      expect(outcomes.tally).to eq(created: 1, already_present: 3)
      ActsAsTenant.with_tenant(tenant) do
        expect(CheckIn.present.where(visitor_id: visitor.id, site_id: site.id).count).to eq(1)
        described_class.depart!(CheckIn.present.find_by!(visitor_id: visitor.id), origin: "desk") # tour suivant
      end
    end
    ActsAsTenant.with_tenant(tenant) { expect([ Visit.count, CheckIn.count ]).to eq([ 20, 20 ]) } # rien des refus ne reste
  end
end
