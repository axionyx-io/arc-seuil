# frozen_string_literal: true

require "rails_helper"

# KIO-03 et plan du lot 1 §4.5 : QR forgé, expiré, d'une autre entité, de finalité croisée, d'une visite annulée
# → refus neutre (même réponse qu'un QR inconnu), aucun passage créé, audit kiosk.qr_rejected avec le motif seul.
RSpec.describe "Kiosque : QR d'arrivée (KIO-03, §4.5)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:globex_site) { create(:site, name: "Globex — siège", tenants: [ globex ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visit) { with_tenant(acme) { create(:visit, site: site, scheduled_at: Time.current.change(hour: 10), host_user: create(:user, name: "David Favre")) } }
  let(:invited) { with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie")) } }

  before { post "/kiosk/activate", params: { code: kiosk.issue_activation_code! } }

  def arrive(token) = post("/kiosk/arrivals", params: { tenant: acme.public_id, token: token })

  def rejections = with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").order(:id).map { |e| e.after_data["reason"] } }

  it "enregistre l'arrivée d'un invité par son QR, une seule fois" do
    token = with_tenant(acme) { QrToken.arrival(invited, origin: "invitation") }
    post "/kiosk/arrivals/lookup", params: { tenant: acme.public_id, token: token }
    # V2-4 et décision de 22h00 : « Marie C. » à confirmer ; hôte et salutation viennent de la confirmation.
    expect(response.parsed_body["candidates"].map { |c| c["label"] }).to eq([ "Marie C." ])
    post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: token }
    expect(response.parsed_body).to include("host" => { "name" => "David Favre" })
    arrive(token)
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      expect(invited.reload.status).to eq("arrived")
      expect(visit.reload.status).to eq("arrived")
      expect(CheckIn.sole).to have_attributes(origin: "kiosk", visitor: invited.visitor)
    end
    arrive(token)
    expect(response).to have_http_status(:not_found)
    expect(rejections).to eq([ "used" ])
  end

  it "refuse un QR forgé, expiré, de sortie, d'une autre entité ou d'une visite annulée, sans rien créer ni journaliser la charge" do
    good = with_tenant(acme) { QrToken.arrival(invited, origin: "invitation") }
    other = with_tenant(globex) do
      globex_visit = create(:visit, site: globex_site)
      QrToken.arrival(create(:visit_visitor, visit: globex_visit), origin: "invitation")
    end
    departure = with_tenant(acme) { QrToken.departure(create(:check_in, visit: visit, site: site)) }
    expired = with_tenant(acme) { QrToken.arrival(invited, expires_at: 1.minute.ago, origin: "invitation") }
    [ "#{good}x", "n'importe quoi", expired, departure, other ].each { |token| arrive(token) }
    with_tenant(acme) { visit.update!(status: "cancelled") }
    arrive(good)
    responses = response.body
    expect(rejections).to eq(%w[invalid invalid expired purpose tenant cancelled])
    expect(responses).to eq({ error: "not_found" }.to_json)
    with_tenant(acme) do
      expect(CheckIn.where(visitor_id: invited.visitor_id).count).to eq(0) # seul le passage fabriqué pour le QR de sortie existe
      expect(AuditEvent.where(action: "kiosk.qr_rejected").map(&:after).join).not_to include(good.first(16))
    end
  end

  it "refuse le QR d'une visite prévue sur un autre site de la même entité" do
    annexe = create(:site, name: "Acme — annexe", tenants: [ acme ])
    elsewhere = with_tenant(acme) { create(:visit_visitor, visit: create(:visit, site: annexe)) }
    arrive(with_tenant(acme) { QrToken.arrival(elsewhere, origin: "invitation") })
    expect(response).to have_http_status(:not_found)
    expect(rejections).to eq([ "site" ])
  end

  describe "relecture b08" do
    it "fait expirer par défaut le QR d'invitation 24 h après la fin prévue de la visite" do
      token = with_tenant(acme) { QrToken.arrival(invited, origin: "invitation") }
      expect(QrToken.verify!(token, :arrival).expires_at).to eq(Time.zone.at((visit.ends_at + 24.hours).to_i))
      travel_to(visit.ends_at + 24.hours + 1.minute) { expect { QrToken.verify!(token, :arrival) }.to raise_error(QrToken::Rejected, /expired/) }
    end

    it "répond 401 à un kiosque révoqué et 429 au-delà du débit sur les routes d'arrivée et de recherche", :frozen_clock do
      json = { "Accept" => "application/json" }
      %w[/kiosk/arrivals/lookup /kiosk/arrivals].each do |path|
        10.times { post path, params: { tenant: acme.public_id, token: "x" } }
        post path, params: { tenant: acme.public_id, token: "x" }
        expect(response).to have_http_status(:too_many_requests), path
      end
      10.times { post "/kiosk/arrivals/by_email", params: { tenant: acme.public_id, email: "x@exemple.ch" } } # V2-3
      post "/kiosk/arrivals/by_email", params: { tenant: acme.public_id, email: "x@exemple.ch" }
      expect(response).to have_http_status(:too_many_requests)
      Rack::Attack.cache.store.clear
      kiosk.revoke!
      [ [ :post, "/kiosk/arrivals/by_email" ], [ :post, "/kiosk/arrivals/lookup" ], [ :post, "/kiosk/arrivals" ] ].each do |verb, path|
        public_send(verb, path, params: { tenant: acme.public_id, email: "x@exemple.ch", token: "x" }, headers: json)
        expect(response).to have_http_status(:unauthorized), path
      end
    end
  end
end
