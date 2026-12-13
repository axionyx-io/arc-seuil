# frozen_string_literal: true

# Visites récurrentes (VIS-06) : règle RFC 5545 restreinte portée par la première visite de la série
# (visits.recurrence) — fréquence quotidienne, hebdomadaire ou mensuelle, intervalle 1 à 12, jours ouvrés seulement
# (quotidienne), date de fin incluse (un an au plus). Les occurrences sont des visites liées (recurrence_parent_id),
# générées à l'heure locale du site (changements d'heure compris) sur un horizon glissant de 90 jours, prolongé chaque
# jour par RecurringVisitsJob. Sous la portée de l'entité.
module VisitRecurrence
  FREQS = %w[daily weekly monthly].freeze
  HORIZON = 90.days
  MAX_SPAN = 1.year
  MAX_OCCURRENCES = 400

  module_function

  # Règle normalisée, ou erreurs { champ => message } si elle est invalide.
  def parse(raw, starts_at)
    raw = raw.to_h.stringify_keys
    return [ nil, {} ] if raw["freq"].blank?

    errors = {}
    errors["recurrence"] = I18n.t("app.forms.invalid") unless FREQS.include?(raw["freq"])
    interval = Integer(raw["interval"].presence || 1, exception: false)
    errors["recurrence"] = I18n.t("app.forms.invalid") unless interval&.between?(1, 12)
    until_date = Date.iso8601(raw["until"].to_s) rescue nil # rubocop:disable Style/RescueModifier
    if until_date.nil? || starts_at.nil? || until_date < starts_at.to_date || until_date > (starts_at + MAX_SPAN).to_date
      errors["recurrence_until"] = I18n.t("app.forms.invalid")
    end
    weekdays_only = ActiveModel::Type::Boolean.new.cast(raw["weekdays_only"]) == true && raw["freq"] == "daily"
    # La première visite garde la date choisie (RFC 5545 : DTSTART compte même hors BYDAY) : un départ le week-end
    # créerait une visite un samedi ou un dimanche malgré « jours ouvrés seulement » (G5 du 13/11, LOW) : refusé.
    errors["recurrence"] = I18n.t("app.visits.weekdays_only_weekend") if weekdays_only && starts_at && (starts_at.saturday? || starts_at.sunday?)
    return [ nil, errors ] if errors.any?

    [ { "freq" => raw["freq"], "interval" => interval, "until" => until_date.iso8601, "weekdays_only" => weekdays_only }, {} ]
  end

  # Heures locales des occurrences de la série jusqu'à `limit` (première visite comprise).
  def schedule(parent, limit: HORIZON.from_now)
    rule = parent.recurrence
    # Créneau d'origine de la racine : un déplacement de la seule première visite ne décale pas la série.
    first = (parent.recurrence_at || parent.scheduled_at).in_time_zone(parent.site.zone)
    last_day = [ Date.iso8601(rule["until"]), limit.in_time_zone(parent.site.zone).to_date ].min
    times = []
    step = 0
    while times.size < MAX_OCCURRENCES
      time = advance(first, rule, step)
      break if time.to_date > last_day

      times << time unless rule["weekdays_only"] && (time.saturday? || time.sunday?)
      step += 1
    end
    times
  end

  def advance(first, rule, step)
    n = step * rule["interval"]
    case rule["freq"]
    when "daily" then first + n.days
    when "weekly" then first + n.weeks
    else first + n.months
    end
  end

  # Crée les occurrences manquantes jusqu'à l'horizon ; retourne le nombre créé.
  def extend!(parent, limit: HORIZON.from_now)
    return 0 if parent.recurrence["ended"] # série entière annulée (VIS-08)

    # Créneaux déjà pris, déplacés ou annulés compris (recurrence_at = créneau d'origine) : jamais recréés (relecture b19).
    existing = series(parent).pluck(:recurrence_at, :scheduled_at).to_set { |origin, at| (origin || at).to_i }
    # Langue du visiteur (ADM-13) reprise. Accord SMS JAMAIS recopié : il est lu au moment de l'envoi (accord de la
    # participation, ou accord durable du contact), décision d'Axionyx du 02/12 21h33 (contrôle du code, SMS-B1).
    visitors = parent.visit_visitors.map { |vv| [ vv.visitor_id, vv.locale ] }
    created = 0
    schedule(parent, limit: limit).each do |time|
      next if existing.include?(time.to_i)

      occurrence = parent.dup
      occurrence.assign_attributes(public_id: nil, scheduled_at: time, recurrence_at: time, recurrence: nil, recurrence_parent: parent,
                                   status: parent.status == VisitApproval::STATUS ? VisitApproval::STATUS : "expected", # VIS-16
                                   cancelled_at: nil, calendar_sequence: 0, created_at: nil, updated_at: nil,
                                   intranet_published_at: nil)
      occurrence.save!
      visitors.each { |visitor_id, locale| VisitVisitor.create!(visit: occurrence, visitor_id: visitor_id, locale: locale) }
      IntranetAnnouncements.changed!(occurrence) # occurrence d'une visite annoncée (INT-05)
      Webhooks.emit_after_commit!("visit.created", occurrence) # INT-08 : à la création ET à chaque prolongation (job)
      created += 1
    end
    created
  end

  def series(visit)
    root_id = visit.recurrence_parent_id || visit.id
    Visit.where(id: root_id).or(Visit.where(recurrence_parent_id: root_id))
  end

  def series_ends_at(visit)
    root = visit.recurrence_parent || visit
    return visit.ends_at unless root.recurrence

    Date.iso8601(root.recurrence["until"]).in_time_zone(visit.site.zone).end_of_day
  end

  # Arrête la série la veille (heure locale du site) de `visit` : ni le job ni l'agenda ne la prolongent au-delà.
  def truncate!(root, before:)
    last_day = before.in_time_zone(root.site.zone).to_date - 1
    root.update!(recurrence: root.recurrence.merge("until" => last_day.iso8601), calendar_sequence: root.calendar_sequence + 1)
  end

  # Annule les occurrences encore attendues de la série à partir de `from` ; retourne le nombre annulé.
  def cancel!(visit, from: visit.scheduled_at)
    series(visit).where(status: VisitChange::OPEN).where(scheduled_at: from..).find_each.sum do |occurrence|
      occurrence.update!(status: "cancelled", cancelled_at: Time.current)
      occurrence.visit_visitors.update_all(status: "cancelled") # rubocop:disable Rails/SkipsModelValidations
      VisitLink.revoke_for!(occurrence)
      1
    end
  end
end
