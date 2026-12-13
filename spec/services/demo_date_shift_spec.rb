# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : ADM-08, URG-07, VIS-01, REC-01, OPT-01, STA-01, STA-02, STA-04, SECU-06, DISP-05 (ordre d'Axionyx du
# 28/11, lot C : jeu de l'entité présentée gelé puis restauré sur son mot ; recalage PAR MORCEAUX, décision d'Axionyx du 28/11 10h57).
# `seuil:demo:recaler FROM=<instant du gel G>` à l'instant de restauration R :
# - jour gelé (date locale de G) : ramené sur le jour de R par morceaux, [07:00, G] → [07:00, R] et [G, F] → [R, F]
#   (F = max(18:00, dernier instant du jour gelé)) : mêmes statuts, même ordre, aucun « sur site » arrivé après R, aucun
#   attendu (venu après G) avant R, aucune heure de nuit ;
# - jours suivants (demain…) : N = date(R) − date(G) jours ; historique : 7·⌊N/7⌋ jours (JOUR DE LA SEMAINE
#   gardé), heure locale gardée (changement d'heure compris) ; les jours ouvrés restés vides entre la fin de
#   l'historique et aujourd'hui sont complétés par le générateur du jeu (aucun jour ouvré vide, aucun jour en double) ;
#   statistiques des 7, 30 et 90 derniers jours cohérentes avec les visites, identiques au gel si N est un multiple de 7 ;
# - R entre 08:00 et 17:00 heure du site, sinon refus ; ajout seul intact (journal et chaîne, signatures) ; un second
#   passage ne décale jamais deux fois (marqueur au journal ; nouveau recalage depuis le dernier R, lui aussi par morceaux).
# Gardes : SEUIL_SHOWCASE=1 et entités exactement demo, demo-partenaire, comme `demo.sh reset`.
RSpec.describe DemoDateShift do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:env) { { "SEUIL_SHOWCASE" => "1", "SMTP_HOST" => "mailpit" } }

  def seed! = expect { Seuil::Seeds::Showcase.new.run }.to output(/Démo : 2 entités/).to_stdout
  def demo = Tenant.find_by!(slug: "demo")
  def partner = Tenant.find_by!(slug: "demo-partenaire")
  def hq = Site.find_by!(public_id: Seuil::Seeds::Showcase.stable_site_id("hq")) # jamais par un nom (noms neutres)
  def shift!(from) = described_class.new(from: from, env: env).call
  def gel = zone.local(2026, 11, 12, 15, 0)

  # Instants du jour gelé, par clé stable : prévu (visite), arrivée et départ (passage) ; plus les statuts.
  def instants(day)
    range = day.in_time_zone(zone).all_day
    [ demo, partner ].flat_map do |tenant|
      with_tenant(tenant) do
        visits = Visit.where(scheduled_at: range).includes(:check_ins).to_a
        visits.flat_map do |v|
          [ [ [ :scheduled, v.id ], v.scheduled_at ], [ [ :end, v.id ], v.scheduled_at + v.duration_min.minutes ] ] +
            v.check_ins.flat_map { |c| [ [ [ :arrived, c.id ], c.arrived_at ], ([ [ :left, c.id ], c.left_at ] if c.left_at) ].compact }
        end
      end
    end.to_h
  end

  def statuses(day) = [ demo, partner ].flat_map { |t| with_tenant(t) { Visit.where(scheduled_at: day.in_time_zone(zone).all_day).pluck(:id, :status) } }.to_h

  def history_days(tenant, today)
    with_tenant(tenant) do
      Visit.where(scheduled_at: ...today.in_time_zone(zone).beginning_of_day).pluck(:scheduled_at).map { |t| t.in_time_zone(zone).to_date }.uniq.size
    end
  end

  # Heures locales des visites d'un jour d'historique (relatif au jour gelé).
  def history_hours(day) = with_tenant(demo) { Visit.where(scheduled_at: day.in_time_zone(zone).all_day).map { |v| v.scheduled_at.in_time_zone(zone).strftime("%H:%M") }.sort }

  def stats(tenant, today) = with_tenant(tenant) { Statistics.report(today - 30, today - 1, today: today).slice(:totals, :rates, :by_hour, :average_stay_min) }

  # Ajout seul : journal d'audit (chaîne d'empreintes) et signatures, lus tels qu'en base.
  def append_only
    ActsAsTenant.without_tenant do
      [ AuditEvent.order(:id).pluck(:id, :digest, :prev_digest, :occurred_at, :created_at),
        Signature.order(:id).pluck(:id, :signed_at, :expires_at, :image_sha256, :created_at, :updated_at) ]
    end
  end

  def chains_ok = [ demo, partner, nil ].map { |tenant| Seuil::Audit.verify(tenant)[:ok] }

  # Ce qu'un utilisateur ajoute à l'écran le jour du gel : une visite (pré-annonce) et un colis (poste d'accueil).
  def add_visit_and_parcel!(day)
    host = User.find_by!(login: "demo.hote")
    with_tenant(demo) do
      VisitBooking.new(actor: host, context: AuthContext.new(host, demo),
                       attributes: { "site" => hq.public_id, "visitor_type" => VisitorType.find_by!(key: "visitor").public_id,
                                     "scheduled_at" => "#{day.iso8601}T15:30", "purpose" => "Ajoutée à l'écran" },
                       visitors: [ { "first_name" => "Nadia", "last_name" => "Ajoutée", "email" => "nadia.ajoutee@visiteurs.example" } ]).call
        .then { |booking| VisitInvitations.deliver!(booking.visit) } # comme le contrôleur après la création
      Parcel.create!(site: hq, recipient_user: host, carrier: "Coursier Test (fictif)", reference: "GEL-0002",
                     received_at: Time.current - 5.minutes, received_by: User.find_by!(login: "demo.accueil"))
    end
  end

  def approval_offset(day) = with_tenant(demo) { Visit.where(status: VisitApproval::STATUS).pick(:scheduled_at).in_time_zone(zone) - day.in_time_zone(zone) }

  # Gel à l'instant g : jeu posé, une visite et un colis ajoutés à l'écran, un job planifié à 18:00 le jour gelé.
  def freeze_gel!(g = gel)
    travel_to(g) do
      seed!
      add_visit_and_parcel!(g.to_date)
      SolidQueue::Job.create!(queue_name: "default", class_name: "NoShowJob", arguments: {}, scheduled_at: g.change(hour: 18))
      day = g.to_date
      { day_counts: day_counts(day), instants: instants(day), statuses: statuses(day), history: [ history_days(demo, day), history_days(partner, day) ],
        stats: [ stats(demo, day), stats(partner, day) ], approval: approval_offset(day), append_only: append_only,
        hours: history_hours(day - 1), g: g }
    end
  end

  # Compteurs du jour (calculés en direct, comme l'écran Statistiques pour aujourd'hui), hors durées (comprimées).
  def day_counts(day)
    [ demo, partner ].map do |tenant|
      with_tenant(tenant) { (DailyStat::COUNTERS - %w[stay_minutes]).to_h { |c| [ c, Statistics.rows(day).sum { |r| r[c.to_sym] } ] } }
    end
  end

  # Invariants du jour gelé ramené sur aujourd'hui, à l'instant r (= maintenant).
  def expect_piecewise(before, r)
    today = r.to_date
    # Aujourd'hui recalculé en direct : mêmes compteurs qu'au gel, signatures comprises (aucune signature postérieure à
    # l'arrivée d'origine ne compte pour une arrivée ramenée).
    expect(day_counts(today)).to eq(before[:day_counts])
    after = instants(today)
    expect(after.keys).to match_array(before[:instants].keys)
    expect(statuses(today)).to eq(before[:statuses])
    expect(before[:statuses].values.uniq).to include("expected", "arrived", "left")
    # Même ordre (non décroissant : un instant d'avant 07:00 est borné à 07:00), aucune heure de nuit. La fin prévue
    # (prévu + duration_min, en minutes entières) est arrondie à la minute : contrôlée à part (après son début).
    keys = before[:instants].reject { |(kind, _), _| kind == :end }.sort_by { |key, t| [ t, key.to_s ] }.map(&:first)
    bad = keys.each_cons(2).reject { |a, b| after[a] <= after[b] }.first(3).map { |a, b| [ a, before[:instants][a].in_time_zone(zone), after[a].in_time_zone(zone), b, before[:instants][b].in_time_zone(zone), after[b].in_time_zone(zone) ] }
    expect(bad).to eq([])
    expect(after.values.map { |t| t.in_time_zone(zone) }).to all(be_between(today.in_time_zone(zone).change(hour: 7), today.in_time_zone(zone).end_of_day))
    after.each do |(kind, id), t|
      was = before[:instants][[ kind, id ]]
      case kind
      when :arrived then expect(t).to be <= r # aucun « sur site » arrivé dans le futur
      when :left then expect([ t <= r, t > after[[ :arrived, id ]] ]).to eq([ true, true ])
      when :scheduled then expect(t > r).to eq(was > before[:g]) # attendu après G → après R ; en retard → en retard
      when :end then expect(t).to be >= after[[ :scheduled, id ]]
      end
    end
    expect_history_kept(today)
    expect(approval_offset(today)).to eq(before[:approval]) # visite à approuver : demain, même heure locale
    # Historique : décalé de 7·⌊N/7⌋ jours, heure locale gardée (la veille du gel, prise comme témoin).
    history_shift = ((today - before[:g].to_date).to_i / 7) * 7
    expect(history_hours(before[:g].to_date - 1 + history_shift)).to eq(before[:hours])
    expect(with_tenant(demo) { Parcel.where(received_at: today.in_time_zone(zone).all_day).where(received_at: ..r).count }).to eq(with_tenant(demo) { Parcel.count })
  end

  # Aucune visite d'historique un samedi ou un dimanche, chaque jour ouvré des 90 derniers jours a des
  # visites (Démo SA), et les statistiques des 7, 30 et 90 derniers jours sont celles des visites en base.
  def expect_history_kept(today)
    days = lambda do |tenant|
      with_tenant(tenant) do
        Visit.where(scheduled_at: (today - 90).in_time_zone(zone)...today.in_time_zone(zone))
             .where.not(id: CheckIn.where(departure_origin: AutoCheckout::ORIGIN).select(:visit_id))
             .pluck(:scheduled_at).map { |t| t.in_time_zone(zone).to_date }.uniq
      end
    end
    # Hors les deux intervenants partis automatiquement hier (REC-08), posés par le jeu même un samedi ou un dimanche.
    expect((days.(demo) + days.(partner)).select { |d| d.saturday? || d.sunday? }).to eq([])
    expect(((today - 90)...today).reject { |d| d.saturday? || d.sunday? } - days.(demo)).to eq([])
    [ demo, partner ].each do |tenant|
      with_tenant(tenant) do
        [ 7, 30, 90 ].each do |window|
          # Tous les compteurs, policy_signed compris : une signature recueillie à une arrivée postérieure ne compte
          # jamais pour une arrivée décalée (Statistics.signed_at_arrival?, décision du 28/11).
          fresh = ((today - window)..(today - 1)).flat_map { |d| Statistics.rows(d) }
          expect(Statistics.report(today - window, today - 1, today: today)[:totals]).to eq(DailyStat::COUNTERS.to_h { |c| [ c, fresh.sum { |r| r[c.to_sym] } ] })
        end
      end
    end
  end

  it "garde le jour de la semaine de l'historique : décalé de 7 jours, statistiques identiques au gel (+7 j)" do
    before = freeze_gel!
    r = zone.local(2026, 11, 19, 9, 30)
    travel_to(r) do
      expect(shift!(gel).days).to eq(7)
      expect_piecewise(before, r)
      expect([ history_days(demo, zone.today), history_days(partner, zone.today) ]).to eq(before[:history])
      expect([ stats(demo, zone.today), stats(partner, zone.today) ]).to eq(before[:stats])
      expect(before[:stats].first[:totals]["arrivals"]).to be > 100
    end
  end

  it "ramène un gel de 15h00 sur une restauration à 09h30 (+3 j), par morceaux" do
    before = freeze_gel!
    r = zone.local(2026, 11, 15, 9, 30)
    travel_to(r) do
      result = shift!(gel)
      expect([ result.days, result.counts["visits"] > 500 ]).to eq([ 3, true ])
      expect_piecewise(before, r)
      # Job planifié à 18:00 le jour gelé (entre G et F) : après R, le jour même, jamais en rafale au redémarrage.
      expect(SolidQueue::ScheduledExecution.pluck(:scheduled_at).map { |t| t.in_time_zone(zone) }).to all(be_between(r, r.end_of_day))
      expect(with_tenant(demo) { Seuil::Adapters::Wifi::DailyPassphrase.new(site_tenant: hq.site_tenant_for(demo)).current? }).to be(true)
    end
  end

  it "ramène un gel de 15h00 sur une restauration à 16h30 (+1 j), par morceaux" do
    before = freeze_gel!
    r = zone.local(2026, 11, 13, 16, 30)
    travel_to(r) do
      expect(shift!(gel).days).to eq(1)
      expect_piecewise(before, r)
    end
  end

  it "refuse une restauration avant 08h00 ou après 17h00, heure du site" do
    freeze_gel!
    [ zone.local(2026, 11, 15, 6, 0), zone.local(2026, 11, 15, 21, 0) ].each do |r|
      travel_to(r) do
        expect { shift!(gel) }.to raise_error(described_class::Refused, /restaure entre 08h00 et 17h00, heure du site \(il est \d\dh00\)/)
      end
    end
  end

  it "ne touche rien en ajout seul : journal d'audit (chaîne vérifiée) et signatures, encore valables" do
    before = freeze_gel!
    travel_to(zone.local(2026, 11, 15, 9, 30)) do
      shift!(gel)
      events, signatures = append_only
      # Signatures gelées intactes ; s'y ajoutent seulement celles des jours ouvrés complétés.
      expect(signatures.first(before[:append_only].last.size)).to eq(before[:append_only].last)
      # Événements gelés intacts ; s'ajoutent le marqueur du recalage (une fois par entité), les départs automatiques
      # d'hier des jours ouvrés complétés et la mise en file des invitations réémises ; chaînes et ancres intactes.
      expect(events.first(before[:append_only].first.size)).to eq(before[:append_only].first)
      added = ActsAsTenant.without_tenant { AuditEvent.where(id: events.drop(before[:append_only].first.size).map(&:first)).pluck(:action) }
      expect([ added.count(described_class::ACTION), (added - [ described_class::ACTION ]).uniq - %w[check_in.left notification.queued] ]).to eq([ 2, [] ])
      expect(chains_ok).to eq([ true, true, true ])
      # Signatures gelées valables (un an) le jour du recalage : dispense de signer et taux de signature gardés.
      expect(with_tenant(demo) { Signature.where(expires_at: Time.current..).count }).to eq(with_tenant(demo) { Signature.count })
    end
  end

  it "ne décale jamais deux fois ; un recalage depuis un état déjà recalé reste correct" do
    before = freeze_gel!
    r1 = zone.local(2026, 11, 15, 9, 30)
    travel_to(r1) do
      shift!(gel)
      expect { shift!(gel) }.to raise_error(described_class::Refused, /déjà recalé \(gel 2026-11-12T15:00:00\+01:00, recalé 2026-11-15T09:30:00\+01:00\).*FROM=2026-11-15T09:30:00\+01:00/)
      expect(shift!(r1).days).to eq(0) # R = G : rien à faire
    end
    # Démonstration le surlendemain, sans nouvelle restauration : depuis le dernier R, par morceaux de nouveau.
    r2 = zone.local(2026, 11, 17, 14, 0)
    travel_to(r2) do
      expect { shift!(gel) }.to raise_error(described_class::Refused, /FROM=2026-11-15T09:30:00\+01:00/)
      expect(shift!(r1).days).to eq(2)
      expect_piecewise(before.merge(g: before[:g]), r2)
      expect(chains_ok).to eq([ true, true, true ])
    end
  end

  it "garde l'heure locale des jours d'historique à travers le passage à l'heure d'hiver" do
    g = zone.local(2026, 10, 23, 15, 0) # vendredi ; dimanche 25/10 : heure d'été → heure d'hiver
    before = freeze_gel!(g)
    r = zone.local(2026, 10, 30, 9, 30) # +7 j : l'historique (22/10 → 29/10) traverse le changement d'heure
    travel_to(r) do
      expect(g.utc_offset).not_to eq(r.utc_offset)
      expect(shift!(g).days).to eq(7)
      expect_piecewise(before, r)
      expect(with_tenant(demo) { Visit.where(scheduled_at: zone.local(2026, 10, 31, 10, 0), status: VisitApproval::STATUS).count }).to eq(1)
    end
  end

  # Décision d'Axionyx du 28/11 12h13 : la visiteuse de la liste d'urgence (arrivée à 14:00 pour 4 h) est SUR SITE à toute
  # heure de restauration permise, et figure sur la liste d'urgence : l'évacuation a quelqu'un à montrer.
  [ [ 8, 0 ], [ 9, 30 ], [ 12, 0 ], [ 17, 0 ] ].each do |hour, minute|
    it "garde sur site la visiteuse de la liste d'urgence pour une restauration à #{format('%02dh%02d', hour, minute)}" do
      freeze_gel!
      r = zone.local(2026, 11, 13, hour, minute)
      travel_to(r) do
        shift!(gel)
        with_tenant(demo) do
          visitor = Visitor.match_in(Visitor.shared, Seuil::Seeds::Showcase::EMERGENCY_VISITOR.slice(:last_name, :first_name, :email).stringify_keys)
          check_in = CheckIn.where(visitor: visitor).order(:arrived_at).last
          visit = check_in.visit
          expect([ check_in.left_at, check_in.arrived_at <= r, visit.scheduled_at + visit.duration_min.minutes > r, visit.status ]).to eq([ nil, true, true, "arrived" ])
          rows = CrossTenant::Emergency.roster(hq, AuthContext.new(User.find_by!(login: "demo.admin"), demo), journal: false)
          expect(rows.to_s).to include(visitor.last_name)
        end
      end
    end
  end

  # Présent du paramétrage de présentation : visite du jour gelé au siège, accord SMS (si numéro), arrivée au poste d'accueil.
  def add_present!(first, phone)
    host = User.find_by!(login: "demo.hote")
    with_tenant(demo) do
      visit = VisitBooking.new(actor: host, context: AuthContext.new(host, demo),
                               attributes: { "site" => hq.public_id, "visitor_type" => VisitorType.find_by!(key: "visitor").public_id,
                                             "scheduled_at" => "#{gel.to_date.iso8601}T14:30", "duration_min" => 240, "purpose" => "Présent" },
                               visitors: [ { "first_name" => first, "last_name" => "Présent", "email" => "#{first.downcase.unicode_normalize(:nfd).delete('^a-z')}.present@visiteurs.example" } ]).call.visit
      participation = visit.visit_visitors.first
      participation.update!(sms_opt_in: true, sms_phone: phone) if phone
      ArrivalRecorder.announced!(participation, site: hq, origin: "desk").id
    end
  end

  # Présents du paramétrage de présentation (URG-07, décision d'Axionyx du 28/11 20h22) : arrivés le jour du gel, avec ou
  # sans accord SMS, ils restent SUR SITE le jour de la restauration (arrivée ramenée sur ce jour, avant R, jamais partis),
  # accord SMS gardé : l'exercice d'évacuation a ses destinataires un autre jour que celui du gel.
  it "garde sur site, arrivés le jour de la restauration, les présents ajoutés avec et sans accord SMS avant le gel" do
    freeze_gel!
    ids = travel_to(gel - 15.minutes) { [ [ "Aurélie", "079 555 01 01" ], [ "Damien", "079 555 01 02" ], [ "Yann", nil ] ].map { |first, phone| add_present!(first, phone) } }
    r = zone.local(2026, 11, 13, 9, 30)
    travel_to(r) do
      shift!(gel)
      with_tenant(demo) do
        rows = CheckIn.where(id: ids).includes(:visit).map do |c|
          [ c.left_at, c.arrived_at.in_time_zone(zone).to_date, c.arrived_at <= r, c.visit.status,
            VisitVisitor.find_by!(visit_id: c.visit_id, visitor_id: c.visitor_id).sms_opt_in ]
        end
        expect(rows).to contain_exactly([ nil, r.to_date, true, "arrived", true ], [ nil, r.to_date, true, "arrived", true ],
                                        [ nil, r.to_date, true, "arrived", false ])
      end
    end
  end

  it "n'envoie aucun export programmé en plus après le recalage (semaine et mois)" do
    before_count = nil
    travel_to(gel) do
      seed!
      with_tenant(demo) { ScheduledExport.create!(user: User.find_by!(login: "demo.admin"), frequency: "monthly", site: nil) }
      ScheduledExportsJob.perform_now(today: gel.to_date) # passage du matin du gel : semaine et mois passés envoyés
      before_count = ActsAsTenant.without_tenant { Notification.where(template: "admin_mailer.scheduled_export").count }
      expect(before_count).to eq(2)
      ScheduledExportsJob.perform_now(today: gel.to_date)
      expect(ActsAsTenant.without_tenant { Notification.where(template: "admin_mailer.scheduled_export").count }).to eq(2) # rien de plus le jour du gel
    end
    travel_to(zone.local(2026, 12, 7, 9, 30)) do # 25 jours plus tard : 4 semaines et 1 mois franchis
      shift!(gel)
      ScheduledExportsJob.perform_now(today: zone.today)
      expect(ActsAsTenant.without_tenant { Notification.where(template: "admin_mailer.scheduled_export").count }).to eq(before_count)
      expect(with_tenant(demo) { ScheduledExport.order(:frequency).pluck(:frequency, :last_period_to) }).to eq([ [ "monthly", Date.new(2026, 11, 30) ], [ "weekly", Date.new(2026, 12, 6) ] ])
    end
  end

  it "réémet les invitations des visites encore attendues vers la boîte interne seulement ; les anciennes sont « remplacées »" do
    freeze_gel!
    r = zone.local(2026, 11, 15, 9, 30)
    travel_to(r) do
      old = with_tenant(demo) { Notification.where(template: "visitor_mailer.invitation").pluck(:id) }
      expect(old.size).to eq(1)
      jobs = ->(name) { SolidQueue::Job.where(class_name: name).count }
      deliveries, relays = jobs.("NotificationDeliveryJob"), jobs.("DemoSmsRelayJob")
      shift!(gel)
      expect([ jobs.("NotificationDeliveryJob") > deliveries, jobs.("DemoSmsRelayJob") - relays ]).to eq([ true, 0 ]) # aucun relais SMS
      expect(WebMock).not_to have_requested(:any, /.*/) # aucun relais extérieur (arc-notifications, SMTP distant)
      with_tenant(demo) do
        expect(Notification.where(id: old).pluck(:status)).to eq([ "replaced" ])
        expected = Visit.where(status: "expected", scheduled_at: r.beginning_of_day..)
        fresh = Notification.where(template: "visitor_mailer.invitation", status: "queued", visit: expected)
        expect(fresh.distinct.count(:visit_id)).to eq(expected.joins(visit_visitors: :visitor).where.not(visit_visitors: { status: "cancelled" }).distinct.count)
        expect(fresh.pluck(:created_at)).to all(be_within(1.second).of(Time.current))
      end
    end
  end

  describe "gardes" do
    before do
      create(:tenant, slug: "demo", name: "Démo SA")
      create(:tenant, slug: "demo-partenaire", name: "Démo Partenaire SA")
    end

    it "refuse une messagerie qui n'est pas la boîte interne de démonstration, avant toute écriture" do
      [ [ "smtp", "smtp.example.com" ], [ "microsoft365", "mailpit" ] ].each do |name, host|
        allow(Seuil::Adapters).to receive(:name_for).and_call_original
        allow(Seuil::Adapters).to receive(:name_for).with(:messaging, tenant: anything).and_return(name)
        travel_to(zone.local(2026, 11, 12, 11, 0)) do
          demo_tenant = Tenant.find_by!(slug: "demo")
          with_tenant(demo_tenant) do
            site = create(:site, tenants: [ demo_tenant ])
            create(:check_in, visit: create(:visit, site: site, scheduled_at: zone.local(2026, 11, 10, 9), status: "arrived"),
                              site: site, arrived_at: zone.local(2026, 11, 10, 9, 5))
          end
          expect { described_class.new(from: zone.local(2026, 11, 10, 15), env: env.merge("SMTP_HOST" => host)).call }
            .to raise_error(described_class::Refused, /boîte interne de démonstration/)
        end
      end
    end

    it "refuse sans SEUIL_SHOWCASE=1" do
      [ {}, { "SEUIL_SHOWCASE" => "0" }, { "SEUIL_SHOWCASE" => "true" } ].each do |bad|
        expect { described_class.new(from: 1.day.ago, env: bad).call }.to raise_error(described_class::Refused, /SEUIL_SHOWCASE=1/)
      end
    end

    it "refuse si les entités ne sont pas exactement demo, demo-partenaire" do
      create(:tenant, slug: "acme", name: "Acme SA")
      expect { shift!(1.day.ago) }.to raise_error(described_class::Refused, /entités inattendues \(acme,demo,demo-partenaire\)/)
      Tenant.find_by!(slug: "acme").update_column(:slug, "demo-partenaire-2") # rubocop:disable Rails/SkipsModelValidations
      expect { shift!(1.day.ago) }.to raise_error(described_class::Refused, /entités inattendues \(demo,demo-partenaire,demo-partenaire-2\)/)
    end

    it "refuse un FROM futur, un jour d'historique, un gel hors journée et une évacuation ouverte" do
      travel_to(zone.local(2026, 11, 12, 11, 0)) do
        expect { shift!(zone.local(2026, 11, 12, 11, 5)) }.to raise_error(described_class::Refused, /postérieur/)
        expect { shift!(zone.local(2026, 11, 10, 15)) }.to raise_error(described_class::Refused, /dernier jour qui a des arrivées est le aucun/)
        demo_tenant = Tenant.find_by!(slug: "demo")
        evacuation = with_tenant(demo_tenant) do
          site = create(:site, tenants: [ demo_tenant ])
          visit = create(:visit, site: site, scheduled_at: zone.local(2026, 11, 10, 9), status: "arrived")
          create(:check_in, visit: visit, site: site, arrived_at: zone.local(2026, 11, 10, 9, 5))
          create(:evacuation, site: site)
        end
        expect { shift!(zone.local(2026, 11, 10, 15)) }.to raise_error(described_class::Refused, /évacuation ouverte \(demo\)/)
        with_tenant(demo_tenant) { evacuation.update!(ended_at: Time.current) }
        # Un jour d'historique (le 09/11) n'est pas le jour du gel ; un gel antérieur à la dernière arrivée non plus.
        expect { shift!(zone.local(2026, 11, 9, 15)) }.to raise_error(described_class::Refused, /dernier jour qui a des arrivées est le 2026-11-10/)
        expect { shift!(zone.local(2026, 11, 10, 9, 0)) }.to raise_error(described_class::Refused, /antérieur à la dernière arrivée ou au dernier départ/)
        # Gel avant l'ouverture (07:00) : la proportion n'a pas de sens.
        with_tenant(demo_tenant) { CheckIn.update_all(arrived_at: zone.local(2026, 11, 10, 6, 30)) } # rubocop:disable Rails/SkipsModelValidations
        expect { shift!(zone.local(2026, 11, 10, 6, 45)) }.to raise_error(described_class::Refused, /gel à 06h45 hors de la journée \(après 07h00 et avant 18h00\)/)
        expect(shift!(zone.local(2026, 11, 10, 15)).days).to eq(2)
      end
    end
  end
end
