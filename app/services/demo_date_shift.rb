# frozen_string_literal: true

# Recalage du jeu de démonstration gelé (ordre d'Axionyx du 28/11, lot C ; recalage PAR MORCEAUX, décision d'Axionyx du
# 28/11 10h57). Le jeu de l'entité présentée est posé une fois, sauvegardé (bin/backup), restauré sur son mot seulement
# (bin/restore), puis `bin/rails seuil:demo:recaler FROM=<instant du gel G, ISO 8601 avec fuseau>` le ramène à l'instant
# de restauration R (maintenant, à la minute), dans le fuseau du site de chaque ligne :
# - JOUR GELÉ (date locale de G) → jour de R, par morceaux, en heure murale (s = heure du jour) :
#     s ≤ 07:00      → 07:00 (bornage : aucun instant avant l'ouverture, jamais une heure de nuit) ;
#     07:00 ≤ s ≤ G  → 07:00 + (s − 07:00) × (R − 07:00) / (G − 07:00) ;
#     G ≤ s ≤ F      → R + (s − G) × (F − R) / (F − G) ;
#     s > F          → s (identité : F est fixe, la fonction reste continue et croissante).
#   F = max(18:00, dernier instant du jour gelé : visites prévues et leur fin, arrivées, départs). La durée prévue
#   d'une visite du jour gelé (duration_min) est recalculée depuis ses extrémités transformées. Ordre et états gardés :
#   un « sur site » est arrivé avant R, un attendu venu après G reste après R, un départ reste après son arrivée.
# - JOURS SUIVANTS (demain, approbation…) : N = date(R) − date(G) jours ; HISTORIQUE (avant le jour gelé) : H = 7·⌊N/7⌋
#   jours, qui garde le JOUR DE LA SEMAINE (aucune visite un dimanche) ; heure locale gardée (changement
#   d'heure compris) ; colonnes `date` : H avant le jour gelé, N sinon. Les N − H jours (0 à 6) restés entre la fin de
#   l'historique et aujourd'hui sont complétés, jours ouvrés seulement, par le générateur du jeu
#   (Showcase#fill_history! : visites, passages, signatures, départs automatiques d'hier, statistiques) ; un jour qui a
#   déjà des visites n'est jamais complété (aucun jour en double).
#
# Inventaire colonne par colonne et raisons : tenu avec la recette de la démonstration. Jamais
# touchées : tables en ajout seul (journal d'audit et ancres, signatures), comptes, sessions, jetons, configuration.
#
# Gardes : SEUIL_SHOWCASE=1 ; entités EXACTEMENT demo et demo-partenaire (garde de `demo.sh reset`) ; G ni futur, ni
# antérieur à la dernière arrivée ou au dernier départ, et sur le dernier jour qui a des arrivées ; G entre 07:00 et F ;
# R entre 08:00 et 17:00 heure du site ; aucune évacuation ouverte. Compte applicatif (DML seulement) : UPDATE ligne à
# ligne, aucun DDL. Chaque entité est traitée sous sa portée (jamais without_tenant).
#
# Idempotence par marqueur : chaque recalage écrit `demo.dates_shifted` (from = G, to = R) au journal de chaque entité,
# dans la même transaction que les dates. Le journal est restauré AVEC la base : une restauration neuve n'a pas de
# marqueur ; une base déjà recalée n'accepte plus que FROM = dernier R (refus explicite sinon, avec la commande à taper),
# et ce nouveau recalage repart de l'état recalé, par morceaux lui aussi.
class DemoDateShift
  class Refused < StandardError; end

  Result = Data.define(:days, :counts)
  # Jour gelé ramené sur le jour cible, dans un fuseau : heures murales en secondes depuis minuit (Rational).
  Plan = Data.define(:zone, :frozen_day, :days, :g, :r, :f) do
    # Historique : multiple de 7 inférieur ou égal à N (jour de la semaine gardé, jamais dans le futur).
    def history_days = (days / 7) * 7
  end

  ZONE = "Europe/Zurich"
  EXPECTED_SLUGS = %w[demo demo-partenaire].freeze
  ACTION = "demo.dates_shifted"
  ACTOR = "seuil:demo:recaler"

  OPENING = 7 * 3600
  CLOSING_MIN = 18 * 3600
  RESTORE_WINDOW = ((8 * 3600)..(17 * 3600))
  TIMESTAMPS = %i[created_at updated_at].freeze
  # Tables métier sous la portée de l'entité : colonnes décalées (datetime à l'heure locale, date de N jours). La
  # première colonne ordonne les mises à jour (décroissant : jamais de doublon transitoire sur un index unique).
  SCOPED = {
    "Visit" => %i[scheduled_at recurrence_at cancelled_at intranet_published_at approval_decided_at anonymized_at] + TIMESTAMPS,
    "VisitVisitor" => %i[reminded_at questionnaire_at] + TIMESTAMPS,
    "CheckIn" => %i[arrived_at left_at safety_viewed_at photo_consent_at overstay_alerted_at left_recorded_at] + TIMESTAMPS,
    "Visitor" => TIMESTAMPS + %i[anonymized_at],
    "VisitorDocument" => %i[uploaded_at] + TIMESTAMPS,
    "Task" => %i[confirmed_at] + TIMESTAMPS,
    "Parcel" => %i[received_at notified_at last_reminded_at closed_at] + TIMESTAMPS,
    "Badge" => %i[issued_at valid_until revoke_requested_at deactivated_at next_attempt_at failing_since alerted_at] + TIMESTAMPS,
    "WifiCredential" => %i[valid_from valid_until sent_at revoked_at] + TIMESTAMPS,
    "EmployeePresence" => %i[arrived_at left_at] + TIMESTAMPS,
    "Evacuation" => %i[started_at ended_at sms_sent_at] + TIMESTAMPS,
    "EvacuationSms" => TIMESTAMPS,
    "RollCallMark" => %i[marked_safe_at] + TIMESTAMPS,
    "InboundInvitation" => %i[starts_at received_at decided_at] + TIMESTAMPS,
    "Notification" => %i[sent_at] + TIMESTAMPS,
    "WatchlistAlert" => %i[handled_at] + TIMESTAMPS,
    "DailyStat" => %i[day] + TIMESTAMPS,
    "ContractorStat" => %i[day] + TIMESTAMPS
  }.freeze

  def initialize(from:, env: ENV, now: Time.current)
    @zone = ActiveSupport::TimeZone[ZONE]
    @from = from.in_time_zone(@zone)
    @env = env
    @now = now.in_time_zone(@zone).change(sec: 0) # à la minute : marqueur exact, arrivées jamais après maintenant
    @plans = {}
  end

  def call
    raise Refused, "réservé à l'instance de démonstration : SEUIL_SHOWCASE=1" unless @env.fetch("SEUIL_SHOWCASE", "") == "1"

    tenants = expected_tenants!
    raise Refused, "FROM=#{@from.iso8601} est postérieur à maintenant (#{@now.iso8601})" if @from > @now

    check_marker!(tenants.first)
    return Result.new(days: 0, counts: {}) if @from == @now

    check_data!(tenants)
    check_messaging!(tenants)
    plan = plan_for(@zone, tenants)
    check_window!(plan)
    site_zones.each_value { |zone| plan_for(zone, tenants) } # tous les plans AVANT la première écriture (F lu tel que gelé)
    counts = Hash.new(0)
    ApplicationRecord.transaction do
      tenants.each { |tenant| ActsAsTenant.with_tenant(tenant) { shift_tenant!(tenant, counts) } }
      # Tables techniques sans portée (liste blanche de spec/isolation) : seules les entités fictives existent (garde).
      counts["site_tenants"] += shift!(SiteTenant.where(tenant_id: tenants.map(&:id)), %i[wifi_passphrase_updated_at])
      counts["sms_credits"] += shift!(SmsCredit.all, %i[day] + TIMESTAMPS)
    end
    counts.merge!(shift_queue!)
    counts["visits_filled"] = fill_history!
    counts.merge!(reissue_visitor_emails!)
    Result.new(days: plan.days, counts: counts)
  end

  private

  def expected_tenants!
    slugs = Tenant.order(:slug).pluck(:slug)
    raise Refused, "entités inattendues (#{slugs.join(',')}) : seules #{EXPECTED_SLUGS.join(',')} sont admises" unless slugs == EXPECTED_SLUGS

    @tenants = Tenant.where(slug: EXPECTED_SLUGS).order(:slug).to_a
  end

  # Dernier recalage inscrit au journal de Démo SA (base déjà recalée depuis sa restauration).
  def check_marker!(tenant)
    last = ActsAsTenant.with_tenant(tenant) { AuditEvent.where(action: ACTION).chronological.last&.after_data }
    return if last.nil? || Time.iso8601(last["to"]) == @from

    raise Refused, "jeu déjà recalé (gel #{last['from']}, recalé #{last['to']}) : pour le recaler de nouveau, " \
                   "FROM=#{last['to']} (jamais deux décalages depuis le même gel)"
  end

  def check_data!(tenants)
    tenants.each do |tenant|
      ActsAsTenant.with_tenant(tenant) do
        raise Refused, "évacuation ouverte (#{tenant.slug}) : la clore avant de recaler" if Evacuation.where(ended_at: nil).exists?
      end
    end
    # Jour du gel = dernier jour qui a des arrivées (la journée de démonstration) ; G après tout passage enregistré.
    last = tenants.filter_map { |t| ActsAsTenant.with_tenant(t) { [ CheckIn.maximum(:arrived_at), CheckIn.maximum(:left_at) ].compact.max } }.max
    last_day = tenants.filter_map { |t| ActsAsTenant.with_tenant(t) { CheckIn.maximum(:arrived_at) } }.max&.in_time_zone(@zone)&.to_date
    if last_day != @from.to_date
      raise Refused, "le dernier jour qui a des arrivées est le #{last_day&.iso8601 || 'aucun'}, pas celui de FROM=#{@from.iso8601} " \
                     "(FROM = instant du gel de la journée de démonstration)"
    end
    return if last <= @from

    raise Refused, "FROM=#{@from.iso8601} est antérieur à la dernière arrivée ou au dernier départ (#{last.in_time_zone(@zone).iso8601})"
  end

  # Réémission des invitations : boîte INTERNE de démonstration seulement. La
  # messagerie de chaque entité doit être factice, ou le relais SMTP du Mailpit interne (SMTP_HOST=mailpit) ; jamais un
  # relais extérieur ni Microsoft 365. Contrôlé AVANT toute écriture.
  INTERNAL_SMTP_HOST = "mailpit"

  def check_messaging!(tenants)
    tenants.each do |tenant|
      name = Seuil::Adapters.name_for(:messaging, tenant: tenant)
      next if name == "fake" || (name == "smtp" && @env.fetch("SMTP_HOST", "") == INTERNAL_SMTP_HOST)

      raise Refused, "messagerie de #{tenant.slug} : « #{name} » (SMTP_HOST=#{@env.fetch('SMTP_HOST', '')}) ; les invitations " \
                     "réémises ne partent que vers la boîte interne de démonstration (SMTP_HOST=#{INTERNAL_SMTP_HOST})"
    end
  end

  def check_window!(plan)
    unless RESTORE_WINDOW.cover?(plan.r)
      raise Refused, "restaure entre #{hhmm(RESTORE_WINDOW.begin)} et #{hhmm(RESTORE_WINDOW.end)}, heure du site (il est #{hhmm(plan.r)})"
    end
    return if plan.g > OPENING && plan.g < plan.f

    raise Refused, "gel à #{hhmm(plan.g)} hors de la journée (après #{hhmm(OPENING)} et avant #{hhmm(plan.f)}) : " \
                   "la journée gelée ne peut pas être ramenée par morceaux"
  end

  def hhmm(seconds) = format("%<h>02dh%<m>02d", h: seconds.to_i / 3600, m: (seconds.to_i % 3600) / 60)

  # Paramètres du jour gelé dans un fuseau : G, R en heures murales, F = max(18:00, dernier instant du jour gelé).
  def plan_for(zone, tenants = @tenants)
    @plans[zone.name] ||= begin
      from = @from.in_time_zone(zone)
      now = @now.in_time_zone(zone)
      day = from.to_date
      last = frozen_instants(zone, day, tenants).map { |t| wall(t) }.max || 0
      Plan.new(zone: zone, frozen_day: day, days: (now.to_date - day).to_i, g: wall(from), r: wall(now), f: [ CLOSING_MIN, last ].max)
    end
  end

  def frozen_instants(zone, day, tenants)
    range = day.in_time_zone(zone).all_day
    tenants.flat_map do |tenant|
      ActsAsTenant.with_tenant(tenant) do
        visits = Visit.where(scheduled_at: range).pluck(:scheduled_at, :duration_min).flat_map { |at, min| [ at, at + min.to_i.minutes ] }
        checks = CheckIn.where(arrived_at: range).pluck(:arrived_at) + CheckIn.where(left_at: range).pluck(:left_at)
        (visits + checks).map { |t| t.in_time_zone(zone) }.select { |t| t.to_date == day }
      end
    end
  end

  # Heure murale (secondes depuis minuit, sans tenir compte d'un changement d'heure dans la journée).
  def wall(time) = (time.hour * 3600) + (time.min * 60) + time.sec + Rational(time.usec, 1_000_000)

  def piecewise(seconds, plan)
    o = OPENING
    if seconds <= o then o
    elsif seconds <= plan.g then o + ((seconds - o) * (plan.r - o) / (plan.g - o))
    elsif seconds <= plan.f then plan.r + ((seconds - plan.g) * (plan.f - plan.r) / (plan.f - plan.g))
    else seconds
    end
  end

  def shift_tenant!(tenant, counts)
    plan = plan_for(@zone)
    recompute_frozen_durations!
    SCOPED.each { |name, columns| counts[name.constantize.table_name] += shift!(name.constantize.all, columns) }
    # Date de fin d'une série récurrente (visits.recurrence, JSON) : la série garde sa longueur.
    Visit.where.not(recurrence: nil).find_each do |visit|
      rule = visit.recurrence.to_h
      next if rule["until"].blank?

      until_day = Date.iso8601(rule["until"])
      Visit.where(id: visit.id).update_all(recurrence: rule.merge("until" => (until_day + days_for(until_day, plan)).iso8601)) # rubocop:disable Rails/SkipsModelValidations
    end
    shift_scheduled_exports!(plan)
    Seuil::Audit.record(ACTION, subject: tenant, actor: ACTOR, tenant: tenant,
                                after: { "from" => @from.iso8601, "to" => @now.iso8601, "days" => plan.days,
                                         "history_days" => plan.history_days })
  end

  # Visites du jour gelé : durée prévue recalculée depuis ses extrémités transformées (au moins une minute), AVANT le
  # décalage de scheduled_at (lu tel que gelé).
  def recompute_frozen_durations!
    Visit.where(scheduled_at: (@from.to_date - 1).in_time_zone(@zone).beginning_of_day..(@from.to_date + 1).in_time_zone(@zone).end_of_day)
         .pluck(:id, :site_id, :scheduled_at, :duration_min).each do |id, site_id, at, min|
      zone = site_zones.fetch(site_id, @zone)
      next unless at.in_time_zone(zone).to_date == plan_for(zone).frozen_day

      start = shifted(at, zone)
      minutes = [ ((shifted(at + min.to_i.minutes, zone) - start) / 60).round, 1 ].max
      Visit.where(id: id).update_all(duration_min: minutes) if minutes != min # rubocop:disable Rails/SkipsModelValidations
    end
  end

  # Décale chaque ligne dans le fuseau du site de la ligne (fuseau de démonstration sinon). UPDATE par identifiant,
  # sans rappel ni validation (aucun job, aucun journal par ligne, updated_at décalé lui aussi).
  def shift!(relation, columns)
    model = relation.klass
    site_column = model.column_names.include?("site_id") ? :site_id : Arel.sql("NULL")
    rows = relation.reorder(columns.first => :desc).pluck(:id, site_column, *columns)
    rows.each do |id, site_id, *values|
      zone = site_zones.fetch(site_id, @zone)
      changes = columns.zip(values).filter_map { |column, value| [ column, shifted(value, zone) ] unless value.nil? }.to_h
      model.where(id: id).update_all(changes) if changes.any? # rubocop:disable Rails/SkipsModelValidations
    end
    rows.size
  end

  def days_for(day, plan) = day < plan.frozen_day ? plan.history_days : plan.days

  # Date : H jours (historique) ou N jours. Instant du jour gelé : par morceaux, posé sur le jour de R. Autre instant : N jours, heure locale gardée.
  def shifted(value, zone)
    plan = plan_for(zone)
    return value + days_for(value, plan) if value.is_a?(Date) && !value.is_a?(DateTime)

    local = value.in_time_zone(zone)
    return local + days_for(local.to_date, plan).days unless local.to_date == plan.frozen_day

    usec = (piecewise(wall(local), plan) * 1_000_000).round
    day = plan.frozen_day + plan.days
    zone.local(day.year, day.month, day.day, usec / 3_600_000_000, (usec / 60_000_000) % 60, (usec / 1_000_000) % 60, usec % 1_000_000)
  end

  # Exports programmés (décision du 28/11) : AUCUN envoi en plus après un recalage. La dernière période envoyée avance
  # d'autant de périodes qu'il y en a entre le jour gelé et aujourd'hui (semaines du lundi, mois civils) : le job
  # d'export voit aujourd'hui exactement ce qu'il voyait au gel. last_run_at suit la règle générale.
  def shift_scheduled_exports!(plan)
    target = plan.frozen_day + plan.days
    weeks = ((target.beginning_of_week - plan.frozen_day.beginning_of_week) / 7).to_i
    months = ((target.year * 12) + target.month) - ((plan.frozen_day.year * 12) + plan.frozen_day.month)
    ScheduledExport.find_each do |export|
      changes = {}
      changes[:last_run_at] = shifted(export.last_run_at, @zone) if export.last_run_at
      if export.last_period_to
        changes[:last_period_to] = export.frequency == "weekly" ? export.last_period_to + (7 * weeks) : (export.last_period_to >> months).end_of_month
      end
      ScheduledExport.where(id: export.id).update_all(changes) if changes.any? # rubocop:disable Rails/SkipsModelValidations
    end
  end

  # E-mails aux visiteurs de la journée ramenée (décisions d'Axionyx du 28/11, 12h13 et 13h13) : leurs QR et liens
  # portent leur échéance DANS le jeton, échue après le recalage. Réémis par leur chemin normal (jetons neufs, file des
  # envois, boîte interne seulement : check_messaging!), après la transaction comme tout envoi (Notifier) :
  # - visite encore ATTENDUE (aujourd'hui et après) : son dernier e-mail, l'invitation (VisitInvitations, « Renvoyer
  #   l'invitation »), ou le rappel avec son QR (VisitReminder.remind!) si un rappel était parti ;
  # - visiteur SUR SITE dont l'accès Wi-Fi est parti par e-mail : phrase du jour RÉGÉNÉRÉE (SiteTenant, comme
  #   l'administrateur), accès réémis (GuestWifi.reissue!, même identifiant du passage, e-mail par send_email!),
  #   seulement par la phrase du jour ou le contrôleur simulé.
  # Les anciens e-mails de ces visites (invitation, modification, rappel, Wi-Fi) passent « replaced » : visibles dans
  # « Envois », jamais renvoyés (le job de remise ne prend qu'une ligne « queued »).
  REPLACED_FOR_EXPECTED = %w[visitor_mailer.invitation visitor_mailer.updated visitor_mailer.reminder].freeze
  REISSUABLE_WIFI = %w[daily_passphrase fake].freeze

  def reissue_visitor_emails!
    counts = Hash.new(0)
    from = @now.to_date.in_time_zone(@zone).beginning_of_day
    @tenants.each do |tenant|
      ActsAsTenant.with_tenant(tenant) do
        reissue_for_expected!(tenant, from, counts)
        regenerate_daily_passphrases!(tenant, counts)
        reissue_wifi!(from, counts)
      end
    end
    counts
  end

  def reissue_for_expected!(tenant, from, counts)
    Visit.where(status: "expected", scheduled_at: from..).find_each do |visit|
      reminded = Notification.where(visit: visit, template: "visitor_mailer.reminder").where.not(status: "replaced").exists?
      counts["emails_replaced"] += replace!(visit, REPLACED_FOR_EXPECTED)
      # Chaque e-mail rendu révoque les liens de même usage du précédent (VisitorMailer) : seul le DERNIER e-mail d'une
      # visite garde des liens vivants. Une visite déjà rappelée reçoit donc son rappel seul (QR et liens), jamais
      # l'invitation puis le rappel (l'invitation réémise aurait des liens aussitôt révoqués).
      next counts["invitations_reissued"] += VisitInvitations.deliver!(visit).size unless reminded

      visit.visit_visitors.where(status: "expected").find_each do |participation|
        VisitVisitor.where(id: participation.id).update_all(reminded_at: nil) # rubocop:disable Rails/SkipsModelValidations
        counts["reminders_reissued"] += 1 if VisitReminder.remind!(participation.reload, Time.current, tenant)
      end
    end
  end

  # Phrase du jour neuve sur chaque site équipé (Wi-Fi activé, phrase déjà posée) : générée puis activée par le chemin
  # de l'écran « Réglages du site » ; la phrase gelée n'est plus celle du jour.
  def regenerate_daily_passphrases!(tenant, counts)
    SiteTenant.where(tenant_id: tenant.id).find_each do |site_tenant|
      next unless site_tenant.site_settings.wifi_enabled && site_tenant.wifi_ssid.present? && site_tenant.wifi_passphrase.present?

      site_tenant.generate_wifi_passphrase!
      site_tenant.activate_wifi_passphrase!
      counts["wifi_passphrases_regenerated"] += 1
    end
  end

  def reissue_wifi!(from, counts)
    CheckIn.where(left_at: nil, arrived_at: from..).find_each do |check_in|
      next unless WifiCredential.exists?(check_in: check_in, revoked_at: nil, delivery: "email")
      next unless REISSUABLE_WIFI.include?(GuestWifi.adapter(check_in).label) # jamais un contrôleur réel (appel réseau)

      counts["emails_replaced"] += replace!(check_in.visit, %w[visitor_mailer.wifi])
      counts["wifi_reissued"] += 1 if GuestWifi.reissue!(check_in)
    end
  end

  def replace!(visit, templates)
    Notification.where(visit: visit, template: templates).where.not(status: "replaced").update_all(status: "replaced") # rubocop:disable Rails/SkipsModelValidations
  end

  # Jours ouvrés restés vides entre la fin de l'historique décalé et aujourd'hui : complétés par le
  # générateur du jeu, déterministe par jour, comme le passage horaire d'avant le gel. Rend le nombre de visites créées.
  def fill_history!
    require Rails.root.join("db/seeds/showcase").to_s
    before = @tenants.sum { |tenant| ActsAsTenant.with_tenant(tenant) { Visit.count } }
    Seuil::Seeds::Showcase.new.fill_history!
    @tenants.sum { |tenant| ActsAsTenant.with_tenant(tenant) { Visit.count } } - before
  end

  def site_zones
    @site_zones ||= Site.pluck(:id, :time_zone).to_h { |id, name| [ id, ActiveSupport::TimeZone[name.to_s] || @zone ] }
  end

  # Jobs planifiés (base des files) : même règle (par morceaux le jour gelé, N jours sinon) ; un job en retard ne part
  # jamais en rafale au redémarrage. Les tâches récurrentes (config/recurring.yml) ne rattrapent pas les passages manqués.
  def shift_queue!
    counts = {}
    SolidQueue::Record.transaction do
      counts["solid_queue_jobs"] = shift!(SolidQueue::Job.where(finished_at: nil).where.not(scheduled_at: nil), %i[scheduled_at])
      counts["solid_queue_scheduled_executions"] = shift!(SolidQueue::ScheduledExecution.all, %i[scheduled_at])
    end
    counts
  end
end
