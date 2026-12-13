# frozen_string_literal: true

# Statistiques de l'entité (STA-01, STA-02, STA-03), sous sa portée :
# - `rows(day)` calcule les agrégats d'un jour pour chaque site de l'entité (jour dans le fuseau du site) : visites
#   (hors annulées), annulations, arrivées, arrivées pré-annoncées (visite créée à l'avance par un utilisateur),
#   arrivées au kiosque et au poste, arrivées soumises au règlement et celles dont le visiteur avait une signature
#   valable à l'arrivée ;
# - `store!(day)` les enregistre (daily_stats) en remplaçant ceux du jour ; `catch_up!` enregistre chaque jour passé
#   qui a des visites sans agrégats (avant toute purge : les statistiques survivent aux visites, RGPD-02) ;
# - `report(from, to, site:)` assemble la période : agrégats enregistrés jusqu'à avant-hier, calcul à la volée pour hier
#   et aujourd'hui (la nuit n'est peut-être pas encore passée).
# Taux (STA-02) : pré-annonce = arrivées pré-annoncées / arrivées ; signature = signées / soumises au règlement.
# Affluence (STA-04) : arrivées par heure du site (0 à 23) et durée moyenne des visites terminées (départ pointé, jamais le départ automatique), le
# jour de l'arrivée ; une visite à cheval sur minuit compte au jour et à l'heure de son arrivée.
module Statistics
  LIVE_DAYS = 2
  CATCH_UP_MAX = 400
  HOSTS_MAX = 20

  module_function

  def rows(day, sites: ActsAsTenant.current_tenant.sites.to_a)
    sites.flat_map { |site| site_rows(site, day) }
  end

  def store!(day)
    computed = rows(day)
    DailyStat.transaction do
      DailyStat.where(day: day).delete_all
      DailyStat.insert_all(computed.map { |row| row.merge(tenant_id: ActsAsTenant.current_tenant.id) }) if computed.any? # rubocop:disable Rails/SkipsModelValidations
    end
    computed.size
  end

  # Jours passés qui ont des visites mais aucun agrégat (installation antérieure, nuit manquée) ; borné par passage.
  def catch_up!(today: Date.current)
    stored = DailyStat.distinct.pluck(:day).to_set
    candidates = Visit.where(scheduled_at: ...today.beginning_of_day).distinct.pluck(Arel.sql("DATE(scheduled_at)"))
    days = candidates.flat_map { |d| [ d - 1, d, d + 1 ] }.uniq.select { |d| d < today && !stored.include?(d) }.sort.first(CATCH_UP_MAX)
    days.each { |day| store!(day) }
    days.size
  end

  # Jour courant au fuseau du SITE (le premier des sites lus), jamais la date UTC : entre minuit et 01:00 (02:00 l'été) à
  # Zurich, Date.current est encore la veille (recensement des bornes de jour, 29/11).
  def local_today(sites) = Time.current.in_time_zone(Array(sites).first&.zone || Time.zone).to_date

  def report(from, to, site: nil, today: nil)
    summarize(period_rows(from, to, sites: site ? [ site ] : ActsAsTenant.current_tenant.sites.to_a, today: today), from, to)
  end

  # Agrégats de la période : enregistrés, sinon calculés à la volée (hier et aujourd'hui, et tout jour passé qui a des
  # visites sans agrégats : la nuit n'est pas encore passée, ou l'installation est antérieure aux statistiques).
  def period_rows(from, to, sites:, today: nil)
    today ||= local_today(sites)
    live_from = today - (LIVE_DAYS - 1)
    stored = DailyStat.where(day: from..to, site_id: sites.map(&:id)).where(day: ...live_from).to_a.map { |s| s.attributes.symbolize_keys }
    stored_days = stored.map { |r| r[:day] }.to_set
    with_visits = Visit.where(site_id: sites.map(&:id), scheduled_at: (from - 1).beginning_of_day..(to + 1).end_of_day)
                       .distinct.pluck(Arel.sql("DATE(scheduled_at)")).flat_map { |d| [ d - 1, d, d + 1 ] }
    live_days = ((with_visits.select { |d| d.between?(from, to) && d < live_from } - stored_days.to_a) +
                 (([ from, live_from ].max)..to).to_a).uniq
    stored + live_days.flat_map { |day| rows(day, sites: sites) }
  end

  def summarize(rows, from, to)
    totals = DailyStat::COUNTERS.to_h { |c| [ c, rows.sum { |r| r[c.to_sym] } ] }
    types = VisitorType.where(id: rows.map { |r| r[:visitor_type_id] }.uniq).index_by(&:id)
    hosts = User.where(id: rows.map { |r| r[:host_user_id] }.uniq).index_by(&:id)
    sites = Site.where(id: rows.map { |r| r[:site_id] }.uniq).index_by(&:id)
    {
      from: from.iso8601, to: to.iso8601, totals: totals,
      rates: { preannounce: ratio(totals["announced_arrivals"], totals["arrivals"]),
               signature: ratio(totals["policy_signed"], totals["policy_required"]) },
      **affluence(rows, totals),
      by_day: (from..to).map do |day|
        of_day = rows.select { |r| r[:day] == day }
        { day: day.iso8601, visits: of_day.sum { |r| r[:visits] }, arrivals: of_day.sum { |r| r[:arrivals] } }
      end,
      by_type: breakdown(rows, :visitor_type_id) { |id| types[id]&.name },
      by_site: breakdown(rows, :site_id) { |id| sites[id]&.name },
      by_host: breakdown(rows, :host_user_id) { |id| hosts[id]&.name }.first(HOSTS_MAX)
    }
  end

  # STA-04 : arrivées par heure, heure de pointe, durée moyenne (minutes) ; part des arrivées dont l'heure est connue
  # (un jour agrégé avant STA-04 et dont les passages sont purgés garde ses compteurs, sans heures).
  def affluence(rows, totals)
    by_hour = Array.new(DailyStat::HOURS, 0)
    known = 0
    rows.each do |row|
      cells = Array(row[:arrivals_by_hour])
      next if cells.size != DailyStat::HOURS

      cells.each_with_index { |count, hour| by_hour[hour] += count.to_i }
      known += row[:arrivals]
    end
    peak = by_hour.max.zero? ? nil : by_hour.index(by_hour.max)
    { by_hour: by_hour, peak_hour: peak, hours_coverage: ratio(known, totals["arrivals"]),
      average_stay_min: totals["stays"].zero? ? nil : (totals["stay_minutes"].to_f / totals["stays"]).round }
  end

  # Jours agrégés avant STA-04 (heures NULL) : heures et durées reprises des passages encore conservés, sans toucher
  # aux autres compteurs ; seulement si le recalcul retrouve toutes les arrivées enregistrées (sinon une purge est
  # passée : « [] », heures inconnues, plus jamais retenté). Borné par passage.
  def backfill_hours!(limit: CATCH_UP_MAX)
    days = DailyStat.where(arrivals_by_hour: nil).distinct.order(:day).limit(limit).pluck(:day)
    days.each do |day|
      fresh = rows(day).index_by { |r| r.values_at(:site_id, :visitor_type_id, :host_user_id) }
      DailyStat.where(day: day, arrivals_by_hour: nil).find_each do |stat|
        row = fresh[[ stat.site_id, stat.visitor_type_id, stat.host_user_id ]]
        complete = row && row[:arrivals] == stat.arrivals
        stat.update_columns(complete ? row.slice(:arrivals_by_hour, :stay_minutes, :stays) : { arrivals_by_hour: [] }) # rubocop:disable Rails/SkipsModelValidations
      end
    end
    days.size
  end

  def breakdown(rows, key)
    rows.group_by { |r| r[key] }.map do |id, list|
      { name: yield(id) || "—", visits: list.sum { |r| r[:visits] }, arrivals: list.sum { |r| r[:arrivals] } }
    end.sort_by { |entry| -entry[:visits] }
  end

  def ratio(part, whole)
    whole.zero? ? nil : (part.to_f / whole).round(3)
  end

  def site_rows(site, day)
    range = day.in_time_zone(site.zone).all_day
    groups = Hash.new { |h, k| h[k] = Hash.new(0) }
    hours = Hash.new { |h, k| h[k] = Array.new(DailyStat::HOURS, 0) }
    Visit.where(site: site, scheduled_at: range).group(:visitor_type_id, :host_user_id, :status).count.each do |(type, host, status), count|
      groups[[ type, host ]][status == "cancelled" ? "cancelled" : "visits"] += count
      groups[[ type, host ]]["no_shows"] += count if status == "no_show"
    end
    check_ins = CheckIn.where(site: site, arrived_at: range).includes(:journey_version, visit: :visitor_type).to_a
    # Signatures des visiteurs du jour en une requête (PERF-05 : une requête par arrivée coûtait ≈ 500 ms à 100 000 visites).
    # Heure d'arrivée du passage où chaque signature a été recueillie (nil : signée par lien, sans passage).
    signatures = Signature.where(visitor_id: check_ins.map(&:visitor_id).uniq).left_joins(:check_in)
                          .pluck(:visitor_id, :signed_at, :expires_at, CheckIn.arel_table[:arrived_at]).group_by(&:first)
    check_ins.each do |check_in|
      visit = check_in.visit
      bucket = groups[[ visit.visitor_type_id, visit.host_user_id ]]
      bucket["arrivals"] += 1
      bucket["announced_arrivals"] += 1 if visit.created_by_id.present?
      bucket["kiosk_arrivals"] += 1 if check_in.origin == "kiosk"
      bucket["desk_arrivals"] += 1 if check_in.origin == "desk"
      hours[[ visit.visitor_type_id, visit.host_user_id ]][check_in.arrived_at.in_time_zone(site.zone).hour] += 1
      # Départ automatique (REC-08) : heure réglée, pas observée ; il ne fausse pas la durée moyenne.
      if check_in.left_at && check_in.departure_origin != AutoCheckout::ORIGIN
        bucket["stay_minutes"] += ((check_in.left_at - check_in.arrived_at) / 60).round
        bucket["stays"] += 1
      end
      # Règlement évité par le chemin du parcours (ADM-14, V2-14) : il n'était pas à signer. Parcours suivi : la version
      # figée gardée sur le passage, sinon le parcours servi aujourd'hui (E4).
      next unless policy_in_journey?(check_in, site) && !Array(check_in.skipped_screens).include?("policy")

      bucket["policy_required"] += 1
      bucket["policy_signed"] += 1 if signed_at_arrival?(check_in, signatures.fetch(check_in.visitor_id, []))
    end
    now = Time.current
    groups.map do |(type, host), counts|
      DailyStat::COUNTERS.to_h { |c| [ c.to_sym, counts[c] ] }
                         .merge(arrivals_by_hour: hours.fetch([ type, host ]) { Array.new(DailyStat::HOURS, 0) },
                                site_id: site.id, day: day, visitor_type_id: type, host_user_id: host, created_at: now, updated_at: now)
    end
  end

  # Signature du visiteur valable au moment de l'arrivée (faite au passage, par lien à l'avance, ou encore valide) ;
  # signatures : [[visitor_id, signed_at, expires_at, arrivée du passage de la signature], …] déjà chargées pour le jour.
  # Une signature recueillie à une arrivée POSTÉRIEURE ne compte jamais pour celle-ci : sans effet sur des dates réelles
  # (elle est alors datée de plus de 10 minutes après), elle garde juste le taux d'un jeu de démonstration recalé, dont
  # les arrivées sont décalées et les signatures, en ajout seul, gardent leur date (décision du 28/11).
  def policy_in_journey?(check_in, site)
    steps = check_in.journey_version && Journey::Published::Source.new(document: check_in.journey_version.document, version: check_in.journey_version).steps
    steps ||= Journey::Published.for(check_in.visit.visitor_type, site_tenant: site.site_tenant_for(check_in.visit.tenant)).steps
    steps.include?("policy")
  end

  def signed_at_arrival?(check_in, signatures)
    signatures.any? do |_, signed_at, expires_at, signed_arrival|
      signed_at <= check_in.arrived_at + 10.minutes && expires_at >= check_in.arrived_at &&
        (signed_arrival.nil? || signed_arrival <= check_in.arrived_at)
    end
  end
end
