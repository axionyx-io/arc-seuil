# frozen_string_literal: true

# Créneau de publication proposé (V2-18, « un système intelligent », ADR-0031), calculé sur place à partir des seuls
# comptes de Seuil, sans IA ni appel extérieur (A4) et sans donnée personnelle :
#   - arrivées par heure (daily_stats.arrivals_by_hour) des WEEKS mêmes jours de la semaine, heure du site ;
#   - visites attendues (visits.scheduled_at, statut « attendu » ou « à approuver »), à éviter à ± VISIT_MARGIN.
# Seuil ne connaît pas les heures d'ouverture : il n'en invente aucune. Sans historique, il propose DEFAULT_HOUR ce soir
# et le dit. Les passages de l'entité seulement (isolation) : sur un site partagé, ceux des voisins ne sont pas lus.
#
# Rappel : toute heure est SÛRE (la tablette n'applique qu'au repos, ADR-0031 §5) ; le créneau évite seulement qu'elle
# attende ou bascule devant une file.
class KioskQuietSlot
  WEEKS = 8
  STEP = 15.minutes
  LEAD = 15.minutes
  HORIZON = 24.hours
  VISIT_MARGIN = 30.minutes
  DEFAULT_HOUR = 20

  Slot = Data.define(:at, :basis, :weekday, :weeks, :after_hour, :expected) do
    def as_json(*) = { at: at.iso8601, basis: basis, weekday: weekday, weeks: weeks, after_hour: after_hour, expected: expected }
  end

  def initialize(site_tenant, now: Time.current)
    @site_tenant = site_tenant
    @site = site_tenant.site
    @zone = ActiveSupport::TimeZone[@site.time_zone] || Time.zone
    @now = now.in_time_zone(@zone)
  end

  def call
    ActsAsTenant.with_tenant(@site_tenant.tenant) { propose }
  end

  private

  def propose
    candidates = slots.reject { |at| visit_near?(at) }
    return default_slot(candidates) if candidates.empty? || history.values.all? { |day| day.known.zero? }

    scored = candidates.map { |at| [ at, expected_at(at) ] }
    quiet = scored.select { |_, expected| expected.zero? }
    # Préférence : le premier moment calme APRÈS la dernière arrivée habituelle de ce jour-là (la fin de journée), sinon
    # le premier calme, sinon le moins fréquenté.
    after_close = quiet.find { |at, _| (last_busy_hour(at) || -1) < at.hour }
    at, expected = after_close || quiet.first || scored.min_by { |slot_at, value| [ value, slot_at ] }
    day = history[at.wday]
    Slot.new(at: at, basis: "history", weekday: at.wday, weeks: day.known, after_hour: last_busy_hour(at), expected: expected.round(2))
  end

  def slots
    first = ceil_step(@now + LEAD)
    (0...(HORIZON / STEP)).map { |i| first + (i * STEP) }
  end

  def ceil_step(time)
    seconds = time.to_i
    @zone.at(((seconds + STEP.to_i - 1) / STEP.to_i) * STEP.to_i)
  end

  # Arrivées moyennes à l'heure de `at`, sur les mêmes jours de la semaine connus.
  def expected_at(at)
    day = history[at.wday]
    day.known.zero? ? 0.0 : day.by_hour[at.hour].to_f / day.known
  end

  def last_busy_hour(at)
    history[at.wday].by_hour.rindex(&:positive?)
  end

  Day = Data.define(:by_hour, :known)

  # { wday => Day } pour les jours de la semaine qui peuvent tomber dans l'horizon (aujourd'hui et demain).
  def history
    @history ||= [ @now.to_date, @now.to_date + 1 ].uniq.to_h { |date| [ date.wday, history_for(date) ] }
  end

  def history_for(date)
    days = (1..WEEKS).map { |k| date - (7 * k) }
    rows = DailyStat.where(site: @site, day: days).pluck(:day, :arrivals_by_hour)
    by_hour = Array.new(DailyStat::HOURS, 0)
    known = Set.new
    rows.each do |day, cells|
      cells = Array(cells)
      next unless cells.size == DailyStat::HOURS

      known << day
      cells.each_with_index { |count, hour| by_hour[hour] += count.to_i }
    end
    Day.new(by_hour: by_hour, known: known.size)
  end

  def visit_near?(at)
    visit_times.any? { |scheduled| (scheduled - at).abs < VISIT_MARGIN }
  end

  def visit_times
    @visit_times ||= Visit.where(site: @site, status: %w[expected pending_approval])
                          .where(scheduled_at: (@now - VISIT_MARGIN)..(@now + HORIZON + VISIT_MARGIN)).pluck(:scheduled_at)
  end

  def default_slot(candidates)
    evening = @zone.local(@now.year, @now.month, @now.day, DEFAULT_HOUR)
    evening += 1.day if evening < @now + LEAD
    at = candidates.find { |slot| slot >= evening } || candidates.first || evening
    Slot.new(at: at, basis: "default", weekday: at.wday, weeks: 0, after_hour: nil, expected: nil)
  end
end
