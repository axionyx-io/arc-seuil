# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-09 (onglets À venir / Passées), STA-01, STA-03 (période, jour courant, export CSV), STA-05
# (heures des intervenants). Recensement des bornes de jour : « aujourd'hui » se prenait en UTC
# (Time.current.beginning_of_day, Date.current) ; entre minuit et 01:00 (02:00 l'été) à Zurich, le jour courant était
# celui de la veille. Figé à 00:30 (hiver) et 01:30 (été), heure du site, le geste n'étant plus possible en vrai.
# Toujours à venir (l'an prochain) : 00:30 en hiver (UTC+1) et 01:30 en été (UTC+2), soit 23:30 UTC la veille.
Z3_NIGHTS = { "00:30 (hiver)" => [ 1, 12, 0, 30 ], "01:30 (été)" => [ 7, 13, 1, 30 ] }.freeze

RSpec.describe "Bornes de jour au fuseau du site, juste après minuit (z3)", :roles do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:host) { create(:user, name: "David Favre") }

  before { map_groups!(acme) }


  def night(month, day, hour, min) = zone.local(Date.current.year + 1, month, day, hour, min)

  def visit_at(at, status: "expected", arrived: false)
    with_tenant(acme) do
      type = VisitorType.find_by(key: "visitor") || VisitorType.install_defaults!.first
      visitor = create(:visitor, last_name: "Curie")
      visit = create(:visit, site: site, visitor_type: type, host_user: host, scheduled_at: at, duration_min: 30, status: status, created_by: host)
      create(:visit_visitor, visit: visit, visitor: visitor)
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: at, origin: "kiosk") if arrived
      visit
    end
  end

  def tab_ids(tab)
    get "/app/visits", params: { tab: tab }
    expect(response).to have_http_status(:ok)
    response.parsed_body["visits"].pluck("public_id")
  end

  Z3_NIGHTS.each do |label, (month, day, hour, min)|
    context "with #{label} at Zurich" do
      let(:now) { night(month, day, hour, min) }

      it "VIS-09 : la visite attendue d'hier est « passée », celle de 00:10 aujourd'hui « à venir »" do
        yesterday = visit_at((now - 1.day).change(hour: 14))
        early = visit_at(now.change(hour: 0, min: 10))
        travel_to(now) do
          sign_in("a.martin")
          expect([ tab_ids("upcoming").include?(yesterday.public_id), tab_ids("upcoming").include?(early.public_id) ]).to eq([ false, true ])
          expect(tab_ids("past")).to include(yesterday.public_id)
        end
      end

      it "STA-01, STA-03 : le jour courant est celui du site (période du jour acceptée, arrivée de 00:10 comptée)" do
        visit_at(now.change(hour: 0, min: 10), status: "left", arrived: true)
        travel_to(now) do
          sign_in("b.keller")
          today = now.to_date.iso8601
          get "/app/statistics", params: { from: today, to: today }, as: :json
          expect(response).to have_http_status(:ok) # et non « période dans le futur »
          expect(response.parsed_body["totals"]).to include("visits" => 1, "arrivals" => 1)
          get "/app/statistics", params: { range: "7d" }, as: :json
          expect([ response.parsed_body["to"], response.parsed_body["totals"]["arrivals"] ]).to eq([ today, 1 ])
          get "/app/statistics/contractors", params: { from: today, to: today }, as: :json
          expect(response).to have_http_status(:ok)
        end
      end
    end
  end

  it "VIS-09 : en journée, la visite de 00:10 du jour reste « à venir » tant qu'elle est attendue" do
    now = night(7, 13, 10, 0)
    early = visit_at(now.change(hour: 0, min: 10))
    travel_to(now) do
      sign_in("a.martin")
      expect(tab_ids("upcoming")).to include(early.public_id)
    end
  end

  Z3_NIGHTS.each do |label, (month, day, hour, min)|
    it "ADM-04 : à #{label}, l'aperçu d'un e-mail donne la date du jour du site" do
      now = night(month, day, hour, min)
      travel_to(now) do
        sign_in("b.keller")
        post "/app/admin/email_templates/preview", params: { email_template: { template: "host_mailer.visitor_arrived", locale: "fr",
                                                                               subject: "Visite du {{date}}" } }, as: :json
        expect(response.parsed_body["subject"]).to eq("Visite du #{I18n.l(now.to_date, format: :long, locale: :fr)}")
      end
    end
  end

  it "INT-05 : en journée, une visite annoncée commencée à 00:10 (heure du site) et encore en cours reste dans le flux intranet" do
    now = night(7, 13, 10, 0)
    visit = visit_at(now.change(hour: 0, min: 10))
    with_tenant(acme) { visit.update!(announce: true, duration_min: 720) }
    travel_to(now) do
      expect(with_tenant(acme) { IntranetAnnouncements.feed(now: Time.current) }.map(&:id)).to include(visit.public_id)
    end
  end
end
