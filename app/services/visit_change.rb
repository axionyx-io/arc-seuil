# frozen_string_literal: true

# Modification et annulation d'une visite au back-office (VIS-08) : date et heure (dans le fuseau du site), durée,
# motif, hôte (réception seulement, VIS-02) ; pour une série (VIS-06), « cette occurrence » ou « celle-ci et les
# suivantes ». Seule une visite encore attendue change, dans des bornes (une heure dans le passé au plus, deux ans
# devant). Relecture b19 :
#   - le décalage s'applique en heure locale du site (jours + heure), changements d'heure compris ;
#   - « celle-ci et les suivantes » scinde la série : l'ancienne racine s'arrête la veille, l'occurrence touchée
#     devient la racine d'une nouvelle série (sa règle, son créneau) ; ni le job ni l'agenda ne recréent les anciens ;
#   - `calendar` décrit les événements .ics à envoyer, `changed` les visites réellement modifiées, `recipients` les
#     participations à prévenir (jamais une participation déjà annulée) ;
#   - audit avant/après non personnel (heure, durée, hôte par identifiant public).
class VisitChange
  # Visite modifiable ou annulable : attendue, ou encore à approuver (VIS-16 : l'hôte peut la changer ou y renoncer).
  OPEN = %w[expected pending_approval].freeze

  SCOPES = %w[this following].freeze
  PAST_TOLERANCE = 1.hour
  HORIZON = 2.years

  attr_reader :changed, :calendar, :recipients, :original_at

  def initialize(visit:, actor:, context:, scope: "this")
    @visit = visit
    @actor = actor
    @context = context
    @scope = SCOPES.include?(scope.to_s) ? scope.to_s : "this"
    @changed = []
    @calendar = []
  end

  def update!(attributes)
    attributes = attributes.to_h.stringify_keys
    errors = {}
    errors["status"] = I18n.t("app.visits.not_expected") unless OPEN.include?(@visit.status)
    new_start = parse_time(attributes["scheduled_at"], errors)
    duration = parse_duration(attributes["duration_min"], errors)
    host = resolve_host(attributes["host"], errors)
    raise VisitBooking::Invalid, errors if errors.any?

    @day_delta, @local_time = local_shift(new_start)
    # Série « jours ouvrés » (revue de code de VIS-06) : un décalage de jour sur celle-ci et les suivantes ferait tomber des
    # occurrences le week-end (vendredi → samedi) sans réappliquer la règle ; refusé, l'heure ou cette visite seule restent.
    if following? && @day_delta != 0 && (root&.recurrence || @visit.recurrence)&.dig("weekdays_only")
      raise VisitBooking::Invalid, { "scheduled_at" => I18n.t("app.visits.weekdays_only_shift") }
    end
    @recipients = participants(@visit)
    @original_at = @visit.scheduled_at
    Visit.transaction do
      targets = targets_for_update
      targets.each do |visit|
        before = audit_state(visit)
        visit.scheduled_at = shifted(visit.scheduled_at) if new_start
        visit.duration_min = duration if duration
        visit.purpose = attributes["purpose"].to_s.strip.first(500).presence if attributes.key?("purpose")
        visit.host_user = host if host
        next unless visit.changed?

        visit.calendar_sequence += 1
        # Rappel de la veille (VIS-14) : une visite qui change de date retrouve le sien.
        visit.visit_visitors.update_all(reminded_at: nil) if visit.scheduled_at_changed? # rubocop:disable Rails/SkipsModelValidations
        visit.save!
        @changed << visit
        Seuil::Audit.record("visit.updated", subject: visit, before: before, after: audit_state(visit).merge("scope" => @scope))
      end
      split_series!(targets) if @changed.any?
    end
    self
  end

  def cancel!
    raise VisitBooking::Invalid, { "status" => I18n.t("app.visits.not_expected") } unless OPEN.include?(@visit.status)

    @recipients = participants(@visit)
    Visit.transaction do
      targets = targets_for_cancel
      targets.each do |visit|
        before = audit_state(visit)
        visit.update!(status: "cancelled", cancelled_at: Time.current, calendar_sequence: visit.calendar_sequence + 1)
        visit.visit_visitors.update_all(status: "cancelled") # rubocop:disable Rails/SkipsModelValidations
        VisitLink.revoke_for!(visit)
        @changed << visit
        Seuil::Audit.record("visit.cancelled", subject: visit, before: before, after: audit_state(visit).merge("scope" => @scope))
      end
      @calendar = cancel_calendar
    end
    self
  end

  private

  def root = @visit.recurrence_parent

  def following? = @scope == "following"

  def participants(visit) = visit.visit_visitors.includes(:visitor).where.not(status: "cancelled").to_a

  def targets_for_update
    return [ @visit ] unless following?

    VisitRecurrence.series(@visit).where(status: OPEN).where(scheduled_at: @visit.scheduled_at..).order(:scheduled_at).to_a
  end

  alias targets_for_cancel targets_for_update

  # « Celle-ci et les suivantes » au milieu d'une série : l'ancienne racine s'arrête la veille, l'occurrence touchée
  # devient la racine d'une nouvelle série (même règle et même fin). TOUS les membres postérieurs lui sont
  # rattachés, annulés ou déplacés compris (relecture b19 v2) : leur créneau d'origine, décalé comme la série,
  # reste « pris » et le job ne recrée jamais une occurrence annulée. Sur la racine elle-même, les créneaux
  # d'origine de toute la série sont décalés de la même façon.
  def split_series!(_targets)
    @visit.reload # les cibles sont d'autres instances : l'heure et la SEQUENCE à jour sont en base
    if following? && root&.recurrence
      old_root = root
      rule = old_root.recurrence.dup
      split_at = @visit.recurrence_at || @original_at
      later = VisitRecurrence.series(old_root).where.not(id: [ old_root.id, @visit.id ])
                             .where("COALESCE(visits.recurrence_at, visits.scheduled_at) > ?", split_at).to_a
      VisitRecurrence.truncate!(old_root, before: split_at)
      @visit.update!(recurrence: rule, recurrence_parent: nil, recurrence_at: remap(split_at))
      later.each { |v| v.update!(recurrence_parent: @visit, recurrence_at: remap(v.recurrence_at || v.scheduled_at)) }
      @calendar = [ VisitCalendar.entry(old_root.reload), VisitCalendar.entry(@visit.reload) ]
    elsif following? && @visit.recurrence
      VisitRecurrence.series(@visit).find_each { |v| v.update!(recurrence_at: remap(v.recurrence_at || v.scheduled_at)) }
      @calendar = [ VisitCalendar.entry(@visit.reload) ]
    else
      @calendar = [ VisitCalendar::Entry.new(visit: @visit.reload, form: :instance, cancelled: false) ]
    end
  end

  def cancel_calendar
    @visit.reload
    if following? && root&.recurrence
      VisitRecurrence.truncate!(root, before: @visit.recurrence_at || @visit.scheduled_at)
      [ VisitCalendar.entry(root.reload) ]
    elsif following? && @visit.recurrence
      # Série entière annulée : marquée terminée, le job ne la prolonge plus (il prolonge en revanche une série dont
      # seule la racine a été annulée, relecture b19 v2).
      @visit.update!(recurrence: @visit.recurrence.merge("ended" => true))
      [ VisitCalendar.entry(@visit, cancelled: true) ]
    else
      [ VisitCalendar::Entry.new(visit: @visit.reload, form: :instance, cancelled: true) ]
    end
  end

  def parse_time(value, errors)
    return nil if value.blank?

    time = @visit.site.zone.parse(value.to_s)
    return nil if time == @visit.scheduled_at # heure renvoyée inchangée : aucune borne (visite en retard, b19 v2)
    if time && time < Time.current - PAST_TOLERANCE
      # Lot après livraison : refus dit en clair, comme l'avertissement de la fiche, plus « invalide ».
      errors["scheduled_at"] = I18n.t("app.visits.past_move")
      return nil
    end
    if time.nil? || time > Time.current + HORIZON
      errors["scheduled_at"] = I18n.t("app.forms.invalid")
      return nil
    end
    time
  rescue ArgumentError
    errors["scheduled_at"] = I18n.t("app.forms.invalid")
    nil
  end

  def parse_duration(value, errors)
    return nil if value.blank?

    minutes = Integer(value.to_s, exception: false)
    return minutes if minutes&.between?(5, 24 * 60)

    errors["duration_min"] = I18n.t("app.forms.invalid")
    nil
  end

  # Décalage en heure locale du site : nombre de jours et nouvelle heure (relecture b19).
  def local_shift(new_start)
    return [ 0, nil ] if new_start.nil?

    zone = @visit.site.zone
    [ (new_start.in_time_zone(zone).to_date - @visit.scheduled_at.in_time_zone(zone).to_date).to_i, new_start.in_time_zone(zone).then { |t| (t.hour * 3600) + (t.min * 60) + t.sec } ]
  end

  # Composée champ par champ : « minuit + 10 h » vaut 09:00 un jour de 25 heures (25/10).
  def shifted(time)
    zone = @visit.site.zone
    local = time.in_time_zone(zone).to_date + @day_delta
    zone.local(local.year, local.month, local.day, @local_time / 3600, (@local_time % 3600) / 60, @local_time % 60)
  end

  # Créneau d'origine dans la série décalée (inchangé si l'heure ne change pas).
  def remap(origin) = @local_time ? shifted(origin) : origin

  def audit_state(visit)
    { "scheduled_at" => visit.scheduled_at&.utc&.iso8601, "duration_min" => visit.duration_min, "host" => visit.host_user&.public_id,
      "status" => visit.status }
  end

  # Changer d'hôte relève de la réception (visits.create_any) ; l'hôte doit appartenir à l'entité.
  def resolve_host(login, errors)
    login = login.to_s.strip.downcase
    return nil if login.blank? || login == @visit.host_user.login.to_s.downcase
    unless @context.can?(Seuil::Permissions::VISITS_CREATE_ANY)
      errors["host"] = I18n.t("app.forms.invalid")
      return nil
    end

    person = TenantDirectory.new(ActsAsTenant.current_tenant).person(login)
    return User.find_by(login: person.login) || Authentication::DirectorySync.new.upsert(person) if person

    errors["host"] = I18n.t("app.forms.invalid")
    nil
  end
end
