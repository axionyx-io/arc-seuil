# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-09, SECU-02 (audit neutre du 26/11, sécurité visible : les noms tapés à la borne partaient
# dans l'adresse des requêtes, /kiosk/expected?q=… et /kiosk/present?q=…, donc dans les journaux d'accès du serveur
# et du proxy). La recherche part désormais dans le corps d'un POST ; l'ancienne adresse GET n'existe plus.
# (ordre d'Axionyx du 28/11, lot C ; KIO-04) : la recherche de l'HÔTE (/kiosk/hosts?q=…) était restée
# en GET, le nom d'employé tapé partait dans l'adresse ; elle passe aussi en POST.
# V2-3 : la recherche d'un VISITEUR par nom n'existe plus (/kiosk/expected et /kiosk/present : 404 en POST
# comme en GET) ; l'adresse e-mail tapée part dans le corps d'un POST, jamais dans l'adresse.
RSpec.describe "Kiosque : saisie dans le corps de la requête, jamais dans l'adresse", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: Time.current, status: "expected")
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      present = create(:visit, site: site, status: "arrived")
      pierre = create(:visitor, first_name: "Pierre", last_name: "Curie", email: "pierre@radium.example")
      create(:visit_visitor, visit: present, visitor: pierre, status: "arrived")
      create(:check_in, visit: present, visitor: pierre, site: site, arrived_at: 1.hour.ago)
    end
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "retrouve un attendu et un présent par leur e-mail en POST (V2-3), plus jamais par leur nom" do
    post "/kiosk/arrivals/by_email", params: { tenant: acme.public_id, email: "marie@radium.example" }, as: :json
    expect(response).to have_http_status(:ok)
    post "/kiosk/departures/by_email", params: { tenant: acme.public_id, email: "pierre@radium.example" }, as: :json
    expect(response).to have_http_status(:ok)
    post "/kiosk/expected", params: { tenant: acme.public_id, q: "curie" }, as: :json
    expect(response).to have_http_status(:not_found)
    post "/kiosk/present", params: { tenant: acme.public_id, q: "curie" }, as: :json
    expect(response).to have_http_status(:not_found)
  end

  it "cherche un hôte par POST" do
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["hosts"].pluck("name")).to include("David Favre")
  end

  it "ne sert plus la recherche par GET (le nom serait dans l'adresse)" do
    get "/kiosk/arrivals/by_email", params: { tenant: acme.public_id, email: "marie@radium.example" }
    expect(response).to have_http_status(:not_found)
    get "/kiosk/returning", params: { tenant: acme.public_id, email: "marie@radium.example" }
    expect(response).to have_http_status(:not_found)
    get "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    expect(response).to have_http_status(:not_found)
  end

  it "n'écrit plus le terme cherché dans l'adresse côté borne" do
    sources = %w[Expected.vue Departure.vue Returning.vue HostSearch.vue].map { |f| Rails.root.join("app/frontend/kiosk/views", f).read }
    expect(sources.join).not_to match(%r{/kiosk/(expected|present|hosts|returning|arrivals/by_email|departures/by_email)\?})
  end
end
