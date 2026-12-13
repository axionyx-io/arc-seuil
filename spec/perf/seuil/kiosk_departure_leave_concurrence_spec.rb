# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-07 (départ au kiosque), REC-05 (retrait du badge), INT-03 (retrait du Wi-Fi), URG-01 (liste
# d'urgence). Lecture continue de la caméra : cinq départs simultanés avec le même
# QR de sortie, hors transaction de test (chaque fil a sa connexion, comme les fils Puma), comme le fait
# KioskApp::DeparturesController#create (leave! puis after_departure!) : un seul départ (left_at posé une fois), une
# seule ligne check_in.left, un seul retrait de badge et de Wi-Fi mis en file, aucun e-mail ; les quatre autres sont
# refusés (« used », refus neutre). Garde : verrou de la ligne du passage (KioskDeparture#leave!, CheckIn.lock) puis
# « passage encore ouvert ». Mesuré aussi sur la pile locale (w4b_mesure.log). Étape « hors transaction » de bin/ci (:perf).
RSpec.describe KioskDeparture, "#leave! (concurrence)", :perf do
  self.use_transactional_tests = false

  let(:suffix) { SecureRandom.hex(4) }
  let(:tenant) { create(:tenant, name: "Départ #{suffix}", slug: "depart-#{suffix}") }
  let(:site) { create(:site, name: "Départ #{suffix}", tenants: [ tenant ]) }

  def present_check_in
    ActsAsTenant.with_tenant(tenant) do
      visit = create(:visit, site: site, status: "arrived", host_user: create(:user))
      visitor = create(:visitor, first_name: "Rosalind", last_name: "Franklin")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      check_in = create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 5.minutes.ago)
      create(:badge, check_in: check_in, sync_state: "issued", external_ref: "ext-#{SecureRandom.hex(3)}")
      create(:wifi_credential, check_in: check_in)
      check_in
    end
  end

  def race(token, threads)
    gate = Queue.new
    results = Queue.new
    ActiveRecord::Base.connection_pool.release_connection # cinq fils pour une réserve de cinq connexions (comme Puma)
    workers = Array.new(threads) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ActsAsTenant.with_tenant(tenant) do
            gate.pop # tous les fils partent ensemble
            departure = described_class.new(site: site, tenant: tenant, token: token).leave!
            ArrivalRecorder.after_departure!(departure.check_in)
            results << :left
          rescue QrToken::Rejected => e
            results << e.reason
          end
        end
      end
    end
    Timeout.timeout(5) { Thread.pass until workers.all? { |worker| worker.status == "sleep" } } # tous attendent (état)
    threads.times { gate << true }
    workers.each(&:join)
    Array.new(threads) { results.pop }
  end

  # Travaux mis en file pour ce passage ou son badge, par classe (adaptateur de test ou Solid Queue).
  def enqueued(check_in)
    gids = [ check_in.to_global_id.to_s, Badge.find_by!(check_in: check_in).to_global_id.to_s ]
    adapter = ActiveJob::Base.queue_adapter
    if adapter.respond_to?(:enqueued_jobs)
      adapter.enqueued_jobs.select { |job| gids.any? { |gid| job[:args].to_s.include?(gid) } }.map { |job| job[:job].name }.tally
    else
      gids.flat_map { |gid| SolidQueue::Job.where("arguments LIKE ?", "%#{gid}%").pluck(:class_name) }.tally
    end
  end

  it "n'enregistre qu'un départ, une ligne de journal et un retrait pour cinq départs simultanés du même QR, sur 10 tours" do
    10.times do
      check_in = present_check_in
      token = ActsAsTenant.with_tenant(tenant) { QrToken.departure(check_in) }
      outcomes = race(token, 5)
      ActsAsTenant.with_tenant(tenant) do
        check_in.reload
        expect(outcomes.tally).to eq(left: 1, "used" => 4)
        expect(check_in.left_at).to be_present
        expect(AuditEvent.where(action: "check_in.left", subject_type: "CheckIn", subject_id: check_in.id).count).to eq(1)
        expect(enqueued(check_in)).to eq("BadgeSyncJob" => 1, "WifiRevokeJob" => 1)
        expect(Notification.where(visit_id: check_in.visit_id).count).to eq(0)
        expect(Badge.find_by!(check_in: check_in).revoke_requested?).to be(true)
      end
    end
  end
end
