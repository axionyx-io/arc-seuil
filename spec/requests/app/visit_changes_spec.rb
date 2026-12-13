# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : modifier ou annuler une visite (VIS-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:favre) { User.find_by!(login: "d.favre") }

  before do
    map_groups!(acme)
    travel_to Time.zone.parse("2026-10-23 07:00")
    sign_in("d.favre")
  end

  after { travel_back }

  def visit_for(host: favre, **attrs)
    with_tenant(acme) do
      create(:visit, site: site, visitor_type: visitor_type, host_user: host, scheduled_at: Time.utc(2026, 11, 2, 9), **attrs).tap do |v|
        create(:visit_visitor, visit: v, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      end
    end
  end

  def mails = with_tenant(acme) { Notification.order(:id).pluck(:template) }

  # Remet les e-mails en file (comme le ferait Solid Queue) et retourne les messages envoyés.
  def deliver_all
    ActionMailer::Base.deliveries.clear
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).find_each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
    ActionMailer::Base.deliveries.dup
  end

  def ics_of(mail) = MeetingMime.calendar(mail).decoded

  it "déplace une visite à l'heure du site, incrémente la SEQUENCE et envoie un e-mail de mise à jour (.ics, nouveau QR)" do
    visit = visit_for
    patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: "2026-11-03 14:00", duration_min: 30 } }
    expect(response).to have_http_status(:ok)
    expect(visit.reload).to have_attributes(scheduled_at: Time.utc(2026, 11, 3, 13), duration_min: 30, calendar_sequence: 1)
    expect(mails).to eq([ "visitor_mailer.updated" ])
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: visit.visit_visitors.first).updated.message }
    ics = MeetingMime.calendar(mail).decoded
    expect(ics).to include("SEQUENCE:1", "DTSTART:20261103T130000Z", "UID:#{visit.public_id}@arc-seuil")
    expect(mail.attachments.map(&:filename)).to include("qr.png")
  end

  it "annule une visite (METHOD:CANCEL), révoque ses liens et refuse ensuite toute modification" do
    visit = visit_for
    with_tenant(acme) { VisitLink.issue!(visit: visit, visitor: visit.visitors.first, purpose: "sign") }
    delete "/app/visits/#{visit.public_id}"
    expect(response.parsed_body["cancelled"]).to eq(1)
    expect(visit.reload).to have_attributes(status: "cancelled", calendar_sequence: 1)
    with_tenant(acme) { expect([ VisitLink.where(revoked_at: nil).count, visit.visit_visitors.first.status ]).to eq([ 0, "cancelled" ]) }
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: visit.visit_visitors.first).cancelled.message }
    expect(mail.attachments).to be_empty # V2-6 : plus de .ics joint
    expect(MeetingMime.calendar(mail).decoded).to include("METHOD:CANCEL", "STATUS:CANCELLED", "SEQUENCE:1")
    patch "/app/visits/#{visit.public_id}", params: { visit: { purpose: "x" } }
    expect(response).to have_http_status(:unprocessable_content)
  end

  def weekly_series(until_date = "2026-11-30")
    with_tenant(acme) do
      rule, = VisitRecurrence.parse({ freq: "weekly", until: until_date }, Time.utc(2026, 11, 2, 9))
      parent = visit_for(recurrence: rule).tap { |v| VisitRecurrence.extend!(v) }
      VisitRecurrence.series(parent).order(:scheduled_at).to_a
    end
  end

  it "décale une occurrence seule ou celle-ci et les suivantes d'une série (la série est scindée)" do
    series = weekly_series # 2, 9, 16, 23 et 30 novembre (taille vérifiée par les listes ci-dessous)
    deliver_all
    patch "/app/visits/#{series[1].public_id}", params: { scope: "this", visit: { scheduled_at: "2026-11-09 11:00" } }
    expect(series.map { |v| v.reload.scheduled_at.hour }).to eq([ 9, 10, 9, 9, 9 ])
    expect(ics_of(deliver_all.sole)).to include("UID:#{series[0].public_id}@arc-seuil", "RECURRENCE-ID:20261109T090000Z", "DTSTART:20261109T100000Z")
    patch "/app/visits/#{series[2].public_id}", params: { scope: "following", visit: { scheduled_at: "2026-11-16 15:00" } }
    expect(series.map { |v| v.reload.scheduled_at.hour }).to eq([ 9, 10, 14, 14, 14 ])
    # Un seul .ics : l'ancienne série s'arrête le 15/11, une nouvelle série commence le 16/11 à 15 h locales.
    ics = ics_of(deliver_all.sole)
    expect(ics).to include("UID:#{series[0].public_id}@arc-seuil", "UNTIL=20261115T225959Z", "UID:#{series[2].public_id}@arc-seuil",
                           "DTSTART:20261116T140000Z", "RRULE:FREQ=WEEKLY;UNTIL=20261130T225959Z;INTERVAL=1")
    with_tenant(acme) { expect(series.map { |v| v.reload.recurrence_parent_id }).to eq([ nil, series[0].id, nil, series[2].id, series[2].id ]) }
    delete "/app/visits/#{series[3].public_id}", params: { scope: "following" }
    expect(series.map { |v| v.reload.status }).to eq(%w[expected expected expected cancelled cancelled])
    # Annuler la suite d'une série = la tronquer (REQUEST, UNTIL avancé), pas l'annuler entière.
    ics = ics_of(deliver_all.sole)
    expect(ics).to include("METHOD:REQUEST", "UID:#{series[2].public_id}@arc-seuil", "UNTIL=20261122T225959Z")
    expect(ics).not_to include("STATUS:CANCELLED")
  end

  it "ne recrée jamais, au passage du job, une occurrence déplacée ou retranchée de la série" do
    series = weekly_series("2026-12-28")
    expect(series.size).to eq(9)
    patch "/app/visits/#{series[1].public_id}", params: { scope: "this", visit: { scheduled_at: "2026-11-10 09:00" } }
    delete "/app/visits/#{series[6].public_id}", params: { scope: "following" }
    expect(response).to have_http_status(:ok)
    root = with_tenant(acme) { series[0].reload }
    expect(root.recurrence["until"]).to eq("2026-12-13")
    travel 3.weeks
    RecurringVisitsJob.perform_now
    with_tenant(acme) do
      expect(VisitRecurrence.series(root).count).to eq(9)
      expect(Visit.where(status: "expected").order(:scheduled_at).pluck(:scheduled_at).map(&:to_date).map(&:iso8601))
        .to eq(%w[2026-11-02 2026-11-10 2026-11-16 2026-11-23 2026-11-30 2026-12-07])
    end
  end

  it "ne recrée pas une occurrence annulée seule puis passée dans une nouvelle série (scission)" do
    series = weekly_series("2026-12-28")
    delete "/app/visits/#{series[4].public_id}", params: { scope: "this" }
    patch "/app/visits/#{series[2].public_id}", params: { scope: "following", visit: { scheduled_at: "2026-11-16 15:00" } }
    with_tenant(acme) { expect(series[4].reload).to have_attributes(recurrence_parent_id: series[2].id, status: "cancelled") }
    travel 3.weeks
    RecurringVisitsJob.perform_now
    with_tenant(acme) do
      expect(Visit.count).to eq(9)
      expect(Visit.where(status: "expected").where(scheduled_at: Time.utc(2026, 11, 30).all_day).count).to eq(0)
    end
  end

  it "prolonge encore une série dont seule la racine est annulée, plus du tout une série annulée entière" do
    series = weekly_series("2027-06-30")
    delete "/app/visits/#{series[0].public_id}", params: { scope: "this" }
    travel 2.weeks
    expect { RecurringVisitsJob.perform_now }.to change { with_tenant(acme) { Visit.count } }.by(2)
    sign_in("d.favre") # la session d'il y a deux semaines a expiré
    deliver_all
    delete "/app/visits/#{series[1].public_id}", params: { scope: "following" }
    ics = ics_of(deliver_all.first)
    expect(ics).to include("METHOD:REQUEST", "UID:#{series[0].public_id}@arc-seuil", "UNTIL=20261108T225959Z")
    delete "/app/visits/#{series[0].public_id}", params: { scope: "following" }
    expect(response).to have_http_status(:unprocessable_content) # racine déjà annulée
  end

  it "annule une série entière depuis la racine (METHOD:CANCEL avec la règle) et le job ne la prolonge plus" do
    series = weekly_series("2027-06-30")
    deliver_all
    delete "/app/visits/#{series[0].public_id}", params: { scope: "following" }
    ics = ics_of(deliver_all.first)
    expect(ics).to include("METHOD:CANCEL", "STATUS:CANCELLED", "UID:#{series[0].public_id}@arc-seuil", "RRULE:FREQ=WEEKLY")
    travel 2.weeks
    expect { RecurringVisitsJob.perform_now }.not_to(change { with_tenant(acme) { Visit.count } })
  end

  it "journalise l'avant/après de la modification sans donnée personnelle, et accepte une heure renvoyée inchangée" do
    visit = visit_for(scheduled_at: 2.hours.ago)
    patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: visit.scheduled_at.in_time_zone("Europe/Zurich").strftime("%Y-%m-%d %H:%M"), duration_min: 30 } }
    expect(response).to have_http_status(:ok)
    event = with_tenant(acme) { AuditEvent.where(action: "visit.updated").sole }
    expect(event.before_data).to include("duration_min" => 60, "host" => favre.public_id)
    expect(event.after_data).to include("duration_min" => 30, "scope" => "this")
    expect(event.to_json).not_to include("Curie", "radium")
  end

  it "n'envoie rien quand rien ne change, et jamais à un visiteur qui a annulé sa venue" do
    visit = visit_for
    patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: "2026-11-02 10:00", duration_min: visit.duration_min } }
    expect([ response.parsed_body["changed"], response.parsed_body["notified"], mails ]).to eq([ 0, false, [] ])
    with_tenant(acme) do
      create(:visit_visitor, visit: visit, visitor: create(:visitor, last_name: "Bohr", email: "niels@copenhague.example"), status: "cancelled")
    end
    patch "/app/visits/#{visit.public_id}", params: { visit: { duration_min: 45 } }
    expect(deliver_all.flat_map(&:to)).to eq([ "marie@radium.example" ])
  end

  it "réémet les liens d'annulation et de signature dans l'e-mail de mise à jour (les anciens révoqués)" do
    visit = visit_for
    with_tenant(acme) { create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité du site" }) }
    old = with_tenant(acme) { VisitLink.issue!(visit: visit, visitor: visit.visitors.first, purpose: "sign").first }
    patch "/app/visits/#{visit.public_id}", params: { visit: { duration_min: 45 } }
    links = deliver_all.sole.text_part.decoded.scan(%r{/visit/[^\s?]+})
    with_tenant(acme) do
      expect(VisitLink.where(visit: visit, revoked_at: nil).pluck(:purpose)).to contain_exactly("cancel", "sign")
      expect(old.reload.revoked_at).to be_present
    end
    expect(links.size).to eq(2)
  end

  it "décale à l'heure locale du site, même à travers le changement d'heure du 25 octobre" do
    series = with_tenant(acme) do
      rule, = VisitRecurrence.parse({ freq: "daily", until: "2026-10-27" }, Time.utc(2026, 10, 23, 7))
      root = visit_for(recurrence: rule, scheduled_at: Time.utc(2026, 10, 23, 7)).tap { |v| VisitRecurrence.extend!(v) }
      VisitRecurrence.series(root).order(:scheduled_at).to_a
    end
    patch "/app/visits/#{series[1].public_id}", params: { scope: "following", visit: { scheduled_at: "2026-10-24 10:00" } }
    local = series.drop(1).map { |v| v.reload.scheduled_at.in_time_zone("Europe/Zurich").strftime("%d %H:%M") }
    expect(local).to eq([ "24 10:00", "25 10:00", "26 10:00", "27 10:00" ])
  end

  it "refuse une date hors bornes ou une durée aberrante (422)" do
    visit = visit_for
    [ { scheduled_at: "2026-10-20 09:00" }, { scheduled_at: "2029-01-01 09:00" }, { duration_min: 0 }, { duration_min: 100_000 },
      { scheduled_at: "pas une date" } ].each do |attrs|
      patch "/app/visits/#{visit.public_id}", params: { visit: attrs }
      expect(response).to have_http_status(:unprocessable_content)
    end
    expect(visit.reload.calendar_sequence).to eq(0)
  end

  it "plafonne les modifications par session et par visite, et le quota quotidien d'e-mails commun" do
    visit = visit_for
    stub_const("Notifier::DAILY_VISITOR_EMAILS_MAX", 0)
    patch "/app/visits/#{visit.public_id}", params: { visit: { duration_min: 45 } }
    expect([ response.status, response.parsed_body["notified"], visit.reload.duration_min ]).to eq([ 200, false, 45 ])
    Rack::Attack.cache.store.clear
    statuses = Array.new(11) { |i| patch("/app/visits/#{visit.public_id}", params: { visit: { duration_min: 50 + i } }) }
    expect(statuses.last).to eq(429)
  ensure
    Rack::Attack.cache.store.clear
  end

  # Lot RELIQUAT R1 (relecture2 09/12 09:50Z : PATCH 429, retry_after 3600 quelle que soit l'heure du blocage) : le refus
  # donne le délai RESTANT de la fenêtre d'une heure, dans le corps et en Retry-After, que la fiche redit en minutes.
  it "refuse la 11e modification de l'heure avec le délai restant de la fenêtre, pas sa durée entière" do
    visit = visit_for
    Rack::Attack.cache.store.clear
    # 50 minutes après le début d'une fenêtre d'une heure (l'heure pleine suivante) : 10 minutes restent.
    travel_to(Time.zone.at(((Time.now.to_i / 3600) + 1) * 3600 + 3000)) do
      11.times { |i| patch("/app/visits/#{visit.public_id}", params: { visit: { duration_min: 50 + i } }, as: :json) }
      expect([ response.status, response.parsed_body, response.headers["retry-after"] ])
        .to eq([ 429, { "error" => "too_many_requests", "retry_after" => 600 }, "600" ])
    end
  ensure
    Rack::Attack.cache.store.clear
  end

  it "réserve le changement d'hôte à la réception et refuse à l'hôte la visite d'un collègue" do
    own = visit_for
    patch "/app/visits/#{own.public_id}", params: { visit: { host: "a.martin" } }
    expect(response.parsed_body["fields"]).to eq("host" => "valeur non valable")
    other = visit_for(host: create(:user, login: "autre.hote"))
    delete "/app/visits/#{other.public_id}"
    expect(response).to have_http_status(:not_found)
    delete "/app/session"
    sign_in("a.martin")
    patch "/app/visits/#{own.public_id}", params: { visit: { host: "a.martin" } }
    expect(own.reload.host_user.login).to eq("a.martin")
  end

  it "donne à l'écran de détail les actions permises, comme l'API (VIS-08, NOT-02)" do
    visit = visit_for
    get "/app/visits/#{visit.public_id}"
    expect(response.parsed_body["visit"]).to include("can_change" => true, "can_invite" => true, "host_choice" => false,
                                                     "time_zone" => "Europe/Zurich", "scheduled_at" => "2026-11-02T10:00:00+01:00")
    delete "/app/session"
    sign_in("c.rossi") # sécurité : lecture du registre, aucune action
    get "/app/visits/#{visit.public_id}"
    expect(response.parsed_body["visit"]).to include("can_change" => false, "can_invite" => false)
    delete "/app/visits/#{visit.public_id}"
    expect(response).to have_http_status(:forbidden)
  end

  # Revue de code de VIS-06 : décaler d'un jour « celle-ci et les suivantes » d'une série en jours ouvrés ferait tomber des
  # occurrences le week-end ; refusé (rien n'est écrit) ; l'heure seule, ou cette visite seule, restent permises.
  it "refuse de décaler d'un jour la suite d'une série en jours ouvrés, permet l'heure seule ou la visite seule", :aggregate_failures do
    series = with_tenant(acme) do
      rule, = VisitRecurrence.parse({ freq: "daily", until: "2026-11-06", weekdays_only: true }, Time.utc(2026, 11, 2, 9))
      VisitRecurrence.series(visit_for(recurrence: rule).tap { |v| VisitRecurrence.extend!(v) }).order(:scheduled_at).to_a
    end
    patch "/app/visits/#{series[2].public_id}", params: { scope: "following", visit: { scheduled_at: "2026-11-05 10:00" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("jours ouvrés ne se décale pas")
    expect(series.map { |v| v.reload.scheduled_at.to_date.day }).to eq([ 2, 3, 4, 5, 6 ])
    patch "/app/visits/#{series[2].public_id}", params: { scope: "following", visit: { scheduled_at: "2026-11-04 15:00" } }
    expect(response).to have_http_status(:ok)
    patch "/app/visits/#{series[4].public_id}", params: { scope: "this", visit: { scheduled_at: "2026-11-09 15:00" } }
    expect(response).to have_http_status(:ok)
  end

  # Lot après livraison (Axionyx 09/12 08:42Z puis 08:46Z) : le serveur refuse toujours de déplacer une visite plus d'une
  # heure dans le passé (PAST_TOLERANCE), mais le dit en clair, avec la phrase de l'avertissement de la fiche. Une
  # modification qui ne change pas la date (visite déjà passée dont on corrige le motif) passe sans message ; une heure
  # passée aujourd'hui non plus (limite volontaire). Maintenant : 23/10 09:00 à Zurich.
  it "refuse un déplacement vers un jour passé avec une phrase claire ; date inchangée ou heure du jour sans message" do
    get "/app/visits/#{visit_for.public_id}"
    expect(response.parsed_body.dig("visit", "server_time")).to eq("2026-10-23T07:00:00.000Z")

    moved = visit_for
    patch "/app/visits/#{moved.public_id}", params: { visit: { scheduled_at: "2026-10-20 10:00" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to eq("scheduled_at" => "Une visite ne peut pas être déplacée dans le passé.")
    expect(moved.reload.scheduled_at).to eq(Time.utc(2026, 11, 2, 9))

    past = visit_for(scheduled_at: Time.utc(2026, 10, 1, 8))
    patch "/app/visits/#{past.public_id}", params: { visit: { scheduled_at: "2026-10-01 10:00", purpose: "Nom corrigé" } }
    expect(response.parsed_body.slice("changed", "scheduled_in_past", "fields")).to eq("changed" => 1, "scheduled_in_past" => false)

    patch "/app/visits/#{moved.public_id}", params: { visit: { scheduled_at: "2026-10-23 08:30" } }
    expect(response.parsed_body).to include("changed" => 1, "scheduled_in_past" => false)
    patch "/app/visits/#{moved.public_id}", params: { visit: { scheduled_at: "2026-11-05 10:00" } }
    expect(response.parsed_body).to include("changed" => 1, "scheduled_in_past" => false)
  end

  it "seul déplacement vers un jour passé accepté (moins d'une heure, par-dessus minuit) : dit « jour passé »" do
    visit = visit_for
    travel_to Time.utc(2026, 10, 22, 22, 30) # 00:30 le 23/10 à Zurich
    sign_in("d.favre")
    patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: "2026-10-22 23:45" } }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("changed" => 1, "scheduled_in_past" => true)
    expect(visit.reload.scheduled_at).to eq(Time.utc(2026, 10, 22, 21, 45))
  end
end
