# frozen_string_literal: true

# État des files Solid Queue (DISP-06), sans donnée personnelle : sert `GET /up/jobs` (Ops::JobsHealthController).
module JobsHealth
  module_function

  def report(now:, heartbeat_max:, oldest_ready_max:, recurring:)
    ready = SolidQueue::ReadyExecution
    oldest = ready.minimum(:created_at)
    processes = SolidQueue::Process.group(:kind).count
    alive = SolidQueue::Process.where(last_heartbeat_at: (now - heartbeat_max)..).group(:kind).count
    failed = SolidQueue::FailedExecution.where(created_at: (now - 24.hours)..).count
    jobs = recurring.to_h do |class_name, max_age|
      last = SolidQueue::Job.where(class_name: class_name).where.not(finished_at: nil).maximum(:finished_at)
      [ class_name, { last_finished_at: last&.iso8601, late: last.nil? || last < now - max_age } ]
    end
    problems = []
    problems << "no_worker" if alive.fetch("Worker", 0).zero?
    problems << "no_dispatcher" if alive.fetch("Dispatcher", 0).zero?
    problems << "oldest_ready" if oldest && oldest < now - oldest_ready_max
    problems << "failed_24h" if failed.positive?
    {
      status: problems.empty? ? "ok" : "degraded", problems: problems, checked_at: now.iso8601,
      queues: ready.group(:queue_name).count, ready: ready.count, scheduled: SolidQueue::ScheduledExecution.count,
      claimed: SolidQueue::ClaimedExecution.count, oldest_ready_seconds: oldest && (now - oldest).round,
      failed_24h: failed, failed_total: SolidQueue::FailedExecution.count,
      processes: processes, processes_alive: alive, recurring: jobs,
      # Indicatif, sans effet sur le statut : coupe-circuits ouverts dans le processus web qui répond (résilience).
      circuits_open: Seuil::CircuitBreaker.open_counts
    }
  end
end
