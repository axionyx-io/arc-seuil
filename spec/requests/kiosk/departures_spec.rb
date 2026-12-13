# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : départ (KIO-07)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let!(:marie) { present_visitor("Marie", "Curie") }

  def present_visitor(first, last, tenant: acme, at: site, company: "Radium SA")
    with_tenant(tenant) do
      visitor = create(:visitor, first_name: first, last_name: last, company: company, email: "#{first.downcase}.#{last.downcase}@exemple.ch")
      visit = create(:visit, site: at, status: "arrived")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: at, arrived_at: 1.hour.ago)
    end
  end


  before { post "/kiosk/activate", params: { code: kiosk.issue_activation_code! } }

  def leave(token) = post("/kiosk/departures", params: { tenant: acme.public_id, token: token })

  def rejections = with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").order(:id).map { |e| e.after_data["reason"] } }

  it "enregistre le départ par le QR de sortie : left_at, participation et visite « left », une seule fois" do
    token = with_tenant(acme) { QrToken.departure(marie) }
    leave(token)
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      expect(marie.reload.left_at).to be_within(5.seconds).of(Time.current)
      expect(VisitVisitor.find_by!(visit: marie.visit).status).to eq("left")
      expect(marie.visit.reload.status).to eq("left")
      expect(AuditEvent.pluck(:action)).to include("check_in.left")
    end
    leave(token)
    expect(response).to have_http_status(:not_found)
    expect(rejections).to eq([ "used" ])
  end

  it "refuse un QR d'arrivée, forgé, expiré, d'une autre entité ou d'un autre site, sans rien modifier" do
    arrival = with_tenant(acme) { QrToken.arrival(VisitVisitor.find_by!(visit: marie.visit), origin: "invitation") }
    expired = with_tenant(acme) { QrToken.departure(marie, expires_at: 1.minute.ago) }
    globex_site = create(:site, tenants: [ globex ])
    other_tenant = with_tenant(globex) { QrToken.departure(present_visitor("Gian", "Meier", tenant: globex, at: globex_site)) }
    elsewhere = with_tenant(acme) { QrToken.departure(present_visitor("Paul", "Langevin", at: create(:site, tenants: [ acme ]))) }
    [ arrival, "faux", expired, other_tenant, elsewhere ].each { |token| leave(token) }
    expect(rejections).to eq(%w[purpose invalid expired tenant site])
    expect(with_tenant(acme) { marie.reload.left_at }).to be_nil
  end

  # V2-3 : plus de recherche des présents par nom ; l'e-mail exact donne le jeton de sortie (le départ
  # attend la confirmation à l'écran) ; l'ancienne route répond 404.
  it "retrouve le présent du jour par son e-mail exact et part par le jeton rendu ; plus de recherche par nom" do
    post "/kiosk/present", params: { tenant: acme.public_id, q: "cur" }
    expect(response).to have_http_status(:not_found)
    confirmed = identify_and_confirm("departures/by_email", "MARIE.curie@exemple.ch ", tenant: acme)
    expect(response.body).not_to include("Radium", "@")
    leave(confirmed["token"])
    expect(response).to have_http_status(:created)
    post "/kiosk/departures/by_email", params: { tenant: acme.public_id, email: "marie.curie@exemple.ch" }
    expect(response).to have_http_status(:not_found)
  end

  it "laisse la visite ouverte tant qu'un autre participant est présent" do
    with_tenant(acme) do
      colleague = create(:visitor, first_name: "Pierre", last_name: "Curie")
      create(:visit_visitor, visit: marie.visit, visitor: colleague, status: "arrived")
      create(:check_in, visit: marie.visit, visitor: colleague, site: site)
    end
    leave(with_tenant(acme) { QrToken.departure(marie) })
    expect(with_tenant(acme) { marie.visit.reload.status }).to eq("arrived")
  end

  describe "relecture b11" do
    it "exige toujours 3 lettres dans un même mot pour l'hôte (« m c » → 422)" do
      post "/kiosk/hosts", params: { tenant: acme.public_id, q: "m c" }
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "refuse le jeton signé d'un passage inexistant et fait expirer le QR de sortie en fin de journée du site" do
      leave(QrToken.generate(:departure, SecureRandom.uuid_v7, acme, 1.hour.from_now))
      expect(rejections).to eq([ "unknown" ])
      token = with_tenant(acme) { QrToken.departure(marie) }
      expect(QrToken.verify!(token, :departure).expires_at).to eq(Time.zone.at(marie.arrived_at.in_time_zone("Europe/Zurich").end_of_day.to_i))
    end
  end

  it "répond 401 à un kiosque révoqué et 429 au-delà du débit", :frozen_clock do
    10.times { leave("x") }
    leave("x")
    expect(response).to have_http_status(:too_many_requests)
    Rack::Attack.cache.store.clear
    kiosk.revoke!
    post "/kiosk/departures/by_email", params: { tenant: acme.public_id, email: "x@exemple.ch" }, headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)
    post "/kiosk/departures", params: { tenant: acme.public_id, token: "x" }, headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)
  end
end
