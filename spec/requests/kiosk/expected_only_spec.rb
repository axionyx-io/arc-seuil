# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-13 (mode « visiteurs attendus uniquement » qui renvoie les non-annoncés vers l'accueil) :
# réglage par entité sur le site, transmis au kiosque, et refus côté serveur de l'enregistrement sans rendez-vous et de
# la recherche d'hôte ; le visiteur pré-annoncé arrive toujours ; l'aperçu de l'administrateur reste ouvert.
RSpec.describe "Kiosque : visiteurs attendus uniquement (KIO-13)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "delivery" } } } # identité, hôte, récapitulatif

  before do
    map_groups!(acme)
    site.site_tenant_for(acme).update_settings!("expected_only" => true)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "le dit à la tablette, refuse l'arrivée sans rendez-vous et la recherche d'hôte, sans rien enregistrer" do
    get "/kiosk/state"
    expect(response.parsed_body["tenants"].first["expected_only"]).to be(true)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Léo", last_name: "Livreur" } }
    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body).to eq("error" => "expected_only")
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    expect(response).to have_http_status(:forbidden)
    expect(with_tenant(acme) { [ CheckIn.count, Visit.count ] }).to eq([ 0, 0 ])
  end

  it "accueille toujours le visiteur pré-annoncé" do
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: 10.minutes.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
    end
    confirmed = identify_and_confirm("arrivals/by_email", "marie@radium.example", tenant: acme) # V2-3 : e-mail, plus le nom
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: confirmed["token"] }
    expect(response).to have_http_status(:created), response.body
  end

  it "laisse la tablette ouverte aux visiteurs sans rendez-vous quand le mode est retiré" do
    site.site_tenant_for(acme).update_settings!("expected_only" => false)
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    expect(response).to have_http_status(:ok)
  end

  it "garde l'aperçu de l'administrateur ouvert, sans écriture (ADM-08)" do
    token = KioskPreview.issue(tenant: acme, site: site, visitor_type: visitor_type).first
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }, headers: { "Accept" => "application/json", KioskApp::BaseController::PREVIEW_HEADER => token }
    expect(response).to have_http_status(:ok)
  end
end
