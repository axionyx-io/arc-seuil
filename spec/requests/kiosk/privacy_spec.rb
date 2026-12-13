# frozen_string_literal: true

require "rails_helper"

# KIO-09 : aucune donnée d'un autre visiteur ni accès d'administration au kiosque ; recherches limitées et
# journalisées sans le terme ; réponses minimales.
RSpec.describe "Kiosque : confidentialité (KIO-09)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "exige 3 lettres, ne renvoie ni e-mail ni téléphone, et journalise sans le terme" do
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fa" }
    expect(response).to have_http_status(:unprocessable_content)
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "mar" }
    expect(response.body).not_to match(/@|\+41|phone|email/)
    event = with_tenant(acme) { AuditEvent.where(action: "kiosk.search").sole }
    expect(event.after_data).to eq("kind" => "hosts", "results" => 1)
  end

  it "limite les recherches à 30 par minute et par appareil", :frozen_clock do
    30.times { post "/kiosk/hosts", params: { tenant: acme.public_id, q: "mar" } }
    expect(response).to have_http_status(:ok)
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "mar" }
    expect(response).to have_http_status(:too_many_requests)
  end

  it "n'ouvre pas le back-office avec le cookie d'appareil et ne journalise pas les réponses saisies" do
    get "/app/admin/sites"
    expect(response).to redirect_to("/app/session/new")
    log = StringIO.new
    # Niveau de production (info) : les requêtes SQL, en debug, n'y figurent pas.
    Rails.logger.broadcast_to(ActiveSupport::Logger.new(log).tap { |logger| logger.level = :info })
    type = with_tenant(acme) { VisitorType.find_by!(key: "visitor") }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } }
    expect(response).to have_http_status(:created)
    expect(log.string).not_to include("Curie", "radium", "d.favre")
  ensure
    Rails.logger.broadcasts.pop if Rails.logger.respond_to?(:broadcasts) && Rails.logger.broadcasts.size > 1
  end

  it "refuse tout appel d'un kiosque révoqué (401) sur les nouvelles routes" do
    kiosk.revoke!
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "mar" }, headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)
    post "/kiosk/check_ins", params: { tenant: acme.public_id }, headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)
  end
end
