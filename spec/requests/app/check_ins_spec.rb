# frozen_string_literal: true

require "rails_helper"

# Arrivée et départ au poste d'accueil (REC-04, Q-L2-3).
RSpec.describe "Poste d'accueil : arrivée et départ (REC-04)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } } # parcours avec « policy »
  let(:host_user) { create(:user, login: "d.favre", name: "David Favre", email: "d.favre@acme.example") }
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }
  let!(:policy) { with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true) } }
  let!(:participation) do
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, host_user: host_user, scheduled_at: Time.current)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie"))
    end
  end

  def arrive(**params) = post("/app/check_ins", params: { site: site.public_id }.merge(params), as: :json)

  def actions = CrossTenant::AuditTrail.events_for(acme).map(&:action)

  before { map_groups!(acme) }

  it "demande le règlement, puis enregistre l'arrivée d'un attendu signée sur la tablette de la réception" do
    with_tenant(acme) { create(:role_assignment, user: host_user, role: Role.built_in.find_by!(key: "host")) } # hôte membre : prévenu
    sign_in("a.martin")
    arrive(participation: participation.public_id)
    expect([ response.status, response.parsed_body["policies"].pluck("id"), participation.reload.status ])
      .to eq([ 409, [ policy.public_id ], "expected" ])

    arrive(participation: participation.public_id, signature: png, policies: [ { id: policy.public_id, version: 1 } ])
    expect([ response.status, response.parsed_body["host"] ]).to eq([ 201, { "name" => "David Favre" } ])
    with_tenant(acme) do
      check_in = CheckIn.find_by!(public_id: response.parsed_body.dig("check_in", "public_id"))
      expect([ check_in.origin, participation.reload.status, check_in.visit.status ]).to eq(%w[desk arrived arrived])
      expect(Signature.where(check_in: check_in).pluck(:via)).to eq([ "desk" ])
      expect(Notification.where(template: "host_mailer.visitor_arrived", status: "queued").count).to eq(1) # NOT-01, comme au kiosque
    end
    arrived = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "check_in.arrived" }
    expect(arrived.actor_label).to eq("a.martin")
    expect(arrived.after_data).to include("origin" => "desk", "announced" => true, "policy" => "signature")
  end

  it "accepte le règlement remis sur papier : journalisé sans image, sans dispense pour la fois suivante" do
    sign_in("a.martin")
    arrive(participation: participation.public_id, paper_policy: true)
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { Signature.count }).to eq(0)
    paper = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "policy.paper_acknowledged" }
    expect(paper.after_data).to eq("policies" => [ { "kind" => "internal", "version" => 1 } ])
  end

  it "refuse une double arrivée, une visite d'un autre jour et une participation d'une autre entité" do
    sign_in("a.martin")
    arrive(participation: participation.public_id, paper_policy: true)
    arrive(participation: participation.public_id, paper_policy: true)
    expect(response).to have_http_status(:unprocessable_content)
    with_tenant(acme) { participation.visit.update_columns(scheduled_at: 2.days.from_now) } # rubocop:disable Rails/SkipsModelValidations
    other = with_tenant(acme) { create(:visit_visitor, visit: participation.visit) }
    arrive(participation: other.public_id, paper_policy: true)
    expect(response.parsed_body["fields"]).to have_key("visit")
    globex_vv = with_tenant(globex) { create(:visit_visitor) }
    arrive(participation: globex_vv.public_id, paper_policy: true)
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { CheckIn.count }).to eq(1)
  end

  it "enregistre un visiteur sans rendez-vous avec le formulaire de son type et un hôte de l'entité" do
    sign_in("a.martin")
    answers = { first_name: "Lise", last_name: "Meitner", company: "Atome SA" }
    post "/app/check_ins", params: { site: site.public_id, visitor_type: visitor_type.public_id, answers: answers, host: "d.favre",
                                     paper_policy: true }, as: :json
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      check_in = CheckIn.find_by!(public_id: response.parsed_body.dig("check_in", "public_id"))
      expect([ check_in.origin, check_in.visitor.full_name, check_in.visit.host_user.login ]).to eq([ "desk", "Lise Meitner", "d.favre" ])
    end
    post "/app/check_ins", params: { site: site.public_id, visitor_type: visitor_type.public_id, answers: answers, host: "h.rochat" }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to have_key("host") # hôte de Globex
    post "/app/check_ins", params: { site: site.public_id, visitor_type: visitor_type.public_id, answers: { first_name: "X" }, host: "d.favre" }, as: :json
    expect(response.parsed_body["fields"]).to have_key("last_name")
  end

  it "enregistre le départ une fois, journalise l'acteur, et refuse un passage d'une autre entité" do
    sign_in("a.martin")
    arrive(participation: participation.public_id, paper_policy: true)
    id = response.parsed_body.dig("check_in", "public_id")
    post "/app/check_ins/#{id}/departure", as: :json
    expect(response).to have_http_status(:ok)
    expect(participation.reload.status).to eq("left")
    post "/app/check_ins/#{id}/departure", as: :json
    expect(response).to have_http_status(:unprocessable_content)
    left = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "check_in.left" }
    expect(left.map { |e| [ e.actor_label, e.after_data["origin"] ] }).to eq([ %w[a.martin desk] ])
    globex_check_in = with_tenant(globex) { create(:check_in) }
    post "/app/check_ins/#{globex_check_in.public_id}/departure", as: :json
    expect(response).to have_http_status(:not_found)
  end

  it "refuse l'hôte et la sécurité (403) et un site d'une autre entité (404)" do
    %w[d.favre c.rossi].each do |login|
      sign_in(login)
      arrive(participation: participation.public_id, paper_policy: true)
      expect(response).to have_http_status(:forbidden)
      delete "/app/session"
    end
    sign_in("a.martin")
    get "/app/check_ins/new", params: { site: create(:site, tenants: [ globex ]).public_id }, as: :json
    expect(response).to have_http_status(:not_found)
    get "/app/check_ins/new", params: { site: site.public_id }, as: :json
    expect(response.parsed_body["visitor_types"].pluck("key")).to include("visitor", "contractor")
    expect(actions).not_to include("check_in.arrived")
  end
end
