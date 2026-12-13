# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Sonde de santé /up et supervision des files /up/jobs (DISP-06)" do
  it "répond 200 quand l'application démarre" do
    get "/up"
    expect(response).to have_http_status(:ok)
  end

  describe "GET /up/jobs" do
    let(:token) { "ops-#{SecureRandom.hex(16)}" }
    let(:auth) { { "Authorization" => "Bearer #{token}" } }

    around do |example|
      previous = ENV.fetch("SEUIL_OPS_TOKEN", nil)
      ENV["SEUIL_OPS_TOKEN"] = token
      example.run
    ensure
      ENV["SEUIL_OPS_TOKEN"] = previous
    end

    def alive!(kind, at: Time.current)
      SolidQueue::Process.create!(kind: kind, name: "#{kind.downcase}-#{SecureRandom.hex(3)}", pid: 1, hostname: "h", last_heartbeat_at: at)
    end

    def job!(class_name, **attributes)
      SolidQueue::Job.create!(queue_name: "default", class_name: class_name, arguments: "{}", **attributes)
    end

    it "est inactive sans jeton configuré et refuse un jeton absent ou faux" do
      ENV["SEUIL_OPS_TOKEN"] = ""
      get "/up/jobs", headers: auth
      expect(response).to have_http_status(:not_found)
      ENV["SEUIL_OPS_TOKEN"] = token
      get "/up/jobs"
      expect(response).to have_http_status(:unauthorized)
      get "/up/jobs", headers: { "Authorization" => "Bearer #{token}x" }
      expect(response).to have_http_status(:unauthorized)
    end

    it "répond ok avec des processus vivants, sans file en retard ni échec, et publie les tâches de nuit" do
      alive!("Worker")
      alive!("Dispatcher")
      SolidQueue::ReadyExecution.where(job: job!("StatisticsJob", finished_at: 2.hours.ago)).delete_all # terminée
      job!("NotificationDeliveryJob")
      get "/up/jobs", headers: auth
      body = response.parsed_body
      expect(response).to have_http_status(:ok)
      expect(response.headers["Cache-Control"]).to eq("no-store")
      expect(body).to include("status" => "ok", "problems" => [], "ready" => 1, "queues" => { "default" => 1 }, "failed_24h" => 0)
      expect(body.dig("recurring", "StatisticsJob", "late")).to be(false)
      expect(body.dig("recurring", "RetentionPurgeJob")).to eq("last_finished_at" => nil, "late" => true)
    end

    # Tri secu C5 (14/11) : une tâche périodique qui s'arrête doit se voir de la sonde ; aucune n'est oubliée.
    it "publie TOUTES les tâches périodiques de production (config/recurring.yml), dont celles du lot 4" do
      scheduled = YAML.load(ERB.new(Rails.root.join("config/recurring.yml").read).result, aliases: true)
                      .fetch("production").values.filter_map { |task| task["class"] }
      expect(Ops::JobsHealthController::RECURRING.keys).to include(*scheduled)
      expect(Ops::JobsHealthController::RECURRING.keys).to include("VisitReminderJob", "OverstayAlertJob", "ParcelReminderJob",
                                                                   "ScheduledExportsJob", "InboundInvitationsJob")
      alive!("Worker")
      alive!("Dispatcher")
      get "/up/jobs", headers: auth
      expect(response.parsed_body.dig("recurring", "ParcelReminderJob")).to eq("last_finished_at" => nil, "late" => true)
      expect(response).to have_http_status(:ok) # « en retard » ne change jamais le statut
    end

    # Résilience : un annuaire en panne se voit de la supervision, sans clé (ni hôte, ni entité) et sans changer le statut.
    it "compte les coupe-circuits ouverts par domaine, sans clé ni identifiant d'entité, statut inchangé" do
      alive!("Worker")
      alive!("Dispatcher")
      3.times do
        Seuil::CircuitBreaker.call("directory:ldap:ad.acme.example:389:tenant:#{SecureRandom.uuid}", errors: [ IOError ],
                                   fallback: ->(_why) { }) { raise IOError }
      end
      get "/up/jobs", headers: auth
      expect(response.parsed_body).to include("status" => "ok", "circuits_open" => {})
      key = "directory:ldap:ad.acme.example:389:tenant:acme-public-id"
      3.times { Seuil::CircuitBreaker.call(key, errors: [ IOError ], fallback: ->(_why) { }) { raise IOError } }
      get "/up/jobs", headers: auth
      expect(response.parsed_body).to include("status" => "ok", "circuits_open" => { "directory" => 1 })
      expect(response.body).not_to include("ad.acme.example", "acme-public-id")
    end

    it "répond 503 sans processus vivant, avec une tâche prête trop ancienne ou un échec récent" do
      alive!("Worker", at: 10.minutes.ago)
      job = job!("NotificationDeliveryJob", created_at: 20.minutes.ago)
      SolidQueue::ReadyExecution.where(job_id: job.id).update_all(created_at: 20.minutes.ago) # rubocop:disable Rails/SkipsModelValidations
      SolidQueue::FailedExecution.create!(job: job!("WifiCredentialJob"), error: { exception_class: "Timeout", message: "x", backtrace: [] }.to_json)
      get "/up/jobs", headers: auth
      body = response.parsed_body
      expect(response).to have_http_status(:service_unavailable)
      expect(body["problems"]).to contain_exactly("no_worker", "no_dispatcher", "oldest_ready", "failed_24h")
      expect(body["oldest_ready_seconds"]).to be >= 1200
    end
  end
end
