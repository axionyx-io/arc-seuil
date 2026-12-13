# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-08 (webhook « visite créée » sur TOUTE visite créée, CDC l. 648) : pré-annonce, chaque
# occurrence d'une série (à la création et quand le job prolonge l'horizon), visite sans rendez-vous au kiosque et au
# poste d'accueil ; une émission qui échoue ne casse jamais l'action déjà enregistrée (revue cdc_int08, 13/11).
RSpec.describe "Webhook visit.created à chaque chemin de création (INT-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "visitor" } } }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ]) # adresse publique de documentation
    with_tenant(acme) { WebhookEndpoint.create!(url: "https://hooks.acme.example/seuil", secret: "secret-acme", events: WebhookEndpoint::EVENTS) }
  end

  def deliveries(event) = with_tenant(acme) { WebhookDelivery.where(event: event).map { |d| d.payload.dig("data", "visit", "id") } }

  def visit_ids = with_tenant(acme) { Visit.pluck(:public_id) }

  it "émet une livraison par occurrence d'une série, puis pour chaque occurrence ajoutée par le job de prolongation" do
    travel_to(Time.zone.parse("2026-10-05 08:00")) do
      sign_in("a.martin")
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: "2026-10-05 10:30" },
                                    visitors: [ { last_name: "Curie" } ], recurrence: { freq: "weekly", until: "2027-06-01" } }, as: :json
      expect(response).to have_http_status(:created)
      expect(deliveries("visit.created")).to match_array(visit_ids)
    end
    travel_to(Time.zone.parse("2026-11-20 08:00")) do
      before = visit_ids.size
      RecurringVisitsJob.perform_now
      expect(visit_ids.size).to be > before
      expect(deliveries("visit.created")).to match_array(visit_ids)
    end
  end

  it "émet visit.created puis check_in.arrived pour un visiteur sans rendez-vous au kiosque" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Lise", last_name: "Meitner", company: "Atome SA" } }
    expect(response).to have_http_status(:created)
    expect(deliveries("visit.created")).to eq(visit_ids)
    expect(with_tenant(acme) { WebhookDelivery.order(:id).pluck(:event) }).to eq(%w[visit.created check_in.arrived])
  end

  it "émet visit.created pour un visiteur sans rendez-vous enregistré au poste d'accueil" do
    sign_in("a.martin")
    post "/app/check_ins", params: { site: site.public_id, visitor_type: type.public_id, host: "d.favre", paper_policy: true,
                                     answers: { first_name: "Lise", last_name: "Meitner", company: "Atome SA" } }, as: :json
    expect(response).to have_http_status(:created)
    expect(deliveries("visit.created")).to eq(visit_ids)
  end

  it "garde la visite enregistrée et répond 201 quand l'émission du webhook échoue" do
    allow(WebhookEndpoint).to receive(:active).and_raise(ActiveRecord::ConnectionTimeoutError)
    sign_in("a.martin")
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: 2.days.from_now.strftime("%Y-%m-%d 10:00") },
                                  visitors: [ { last_name: "Curie" } ] }, as: :json
    expect(response).to have_http_status(:created)
    expect(visit_ids.size).to eq(1)
    expect(with_tenant(acme) { WebhookDelivery.count }).to eq(0)
  end

  it "n'émet rien pour une visite sans rendez-vous dont la transaction est annulée, et émet après sa validation" do
    host = with_tenant(acme) { create(:user, name: "David Favre") }
    site.site_tenant_for(acme) && type # créés hors de la portée, avant la transaction
    walk_in = lambda do
      ArrivalRecorder.walk_in!(site: site, visitor: Visitor.new(first_name: "Lise", last_name: "Meitner"), host_user: host,
                               visitor_type: type, origin: "desk")
    end
    with_tenant(acme) do
      ActiveRecord::Base.transaction do
        walk_in.call
        expect(WebhookDelivery.count).to eq(0) # rien avant la validation
        raise ActiveRecord::Rollback
      end
      expect(WebhookDelivery.count).to eq(0)
      ActiveRecord::Base.transaction { walk_in.call }
      expect(deliveries("visit.created")).to eq(visit_ids)
    end
  end
end
