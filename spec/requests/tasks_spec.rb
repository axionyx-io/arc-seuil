# frozen_string_literal: true

require "rails_helper"

# VIS-11 : liste de tâches de l'intervenant (checklist sécurité, EPI), définie par type de visiteur, copiée dans la
# visite, confirmée par lien, au kiosque ou au poste d'accueil ; une tâche obligatoire non confirmée refuse l'arrivée au
# kiosque (« adressez-vous à l'accueil ») et demande la confirmation de la réception au poste (Q-L3-8).
RSpec.describe "Tâches de l'intervenant (VIS-11)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:contractor) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "contractor") } }
  let(:visit) { with_tenant(acme) { create(:visit, site: hall, visitor_type: contractor, scheduled_at: Time.current) } }
  let(:participation) { with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Paul", last_name: "Ouvrier", email: "p@ex.ch")) } }
  let(:token) { with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") } }

  before do
    map_groups!(acme)
    with_tenant(acme) { Policy.update_all(active: false) } # rubocop:disable Rails/SkipsModelValidations
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def kiosk_tasks(**params) = post("/kiosk/tasks", params: { tenant: acme.public_id }.merge(params))

  it "présente au kiosque les tâches de la visite (copiées du type), refuse l'arrivée sans les obligatoires, puis l'accepte" do
    kiosk_tasks(token: token)
    tasks = response.parsed_body["tasks"]
    expect(tasks.pluck("id")).to eq(%w[t0 t1])
    expect(tasks.first).to include("required" => true, "kind" => "checklist", "label" => include("consignes de sécurité"))
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token, tasks: [ "t0" ] }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.dig("fields", "tasks")).to include("Adressez-vous à l'accueil")
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token, tasks: %w[t0 t1] }
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { visit.tasks.pluck(:confirmed_via) }).to eq(%w[kiosk kiosk])
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("task.confirmed")
  end

  it "laisse confirmer par le lien de l'invitation : l'écran du kiosque n'a plus rien à présenter" do
    link_token = with_tenant(acme) { VisitLink.issue!(visit: visit, visitor: participation.visitor, purpose: "sign") }.last
    get "/visit/#{link_token}"
    expect(response.body).to include("consignes de sécurité")
    post "/visit/#{link_token}/tasks", params: { tasks: %w[t0 t1 admin] }
    expect(response.parsed_body).to include("missing_required" => 0)
    kiosk_tasks(token: token)
    expect(response.parsed_body["tasks"]).to eq([])
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { visit.tasks.pluck(:confirmed_via) }).to eq(%w[link link])
  end

  it "présente le modèle au visiteur sans rendez-vous et refuse l'arrivée sans les obligatoires" do
    kiosk_tasks(visitor_type: contractor.public_id)
    expect(response.parsed_body["tasks"].size).to eq(2)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: contractor.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Léa", last_name: "Monteuse", company: "Échafaudages SA" } }
    expect(response.parsed_body.dig("fields", "tasks")).to be_present
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: contractor.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Léa", last_name: "Monteuse", company: "Échafaudages SA" }, tasks: %w[t0 t1] }
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { Task.pluck(:confirmed_via).uniq }).to eq([ "kiosk" ])
  end

  it "au poste d'accueil, demande la confirmation de la réception (409 avec la liste), puis enregistre « desk »" do
    sign_in("a.martin")
    post "/app/check_ins", params: { site: hall.public_id, participation: participation.public_id }, as: :json
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include("error" => "tasks_required")
    expect(response.parsed_body["tasks"].pluck("id")).to eq(%w[t0 t1])
    post "/app/check_ins", params: { site: hall.public_id, participation: participation.public_id, tasks_confirmed: true }, as: :json
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { visit.tasks.pluck(:confirmed_via) }).to eq(%w[desk desk])
  end

  it "valide le modèle de tâches du type (libellé, type, obligatoire, 20 au plus)" do
    sign_in("b.keller")
    patch "/app/admin/visitor_types/#{contractor.public_id}", params: { visitor_type: { task_templates: [ { kind: "ppe", required: "true", label_i18n: { fr: "Gilet" } } ] } }, as: :json
    expect(response.parsed_body.dig("visitor_type", "task_templates")).to eq([ { "label_i18n" => { "fr" => "Gilet" }, "kind" => "ppe", "required" => true } ])
    patch "/app/admin/visitor_types/#{contractor.public_id}", params: { visitor_type: { task_templates: [ { kind: "danse", required: "true", label_i18n: { fr: "X" } } ] } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
  end
end
