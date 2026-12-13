# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-07, V2-3, V2-4, V2-13 (assemblage des lots A et C). Départ à la borne par l'e-mail exact (lot A :
# jeton rendu après confirmation, salutation d'au revoir) d'un visiteur à qui l'accueil a remis le badge n° 1234 (lot C,
# mode « numéro ») : la réponse porte la salutation ET le badge à rendre ; en mode « exos », aucun numéro.
RSpec.describe "Borne : départ par e-mail avec badge numéroté à rendre (A+C)", :midday, :roles do
  let(:acme) { create(:tenant, :acme, badge_mode: "number") }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let!(:marie) do
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie.curie@exemple.ch")
      visit = create(:visit, site: site, status: "arrived")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago, badge_number: "1234")
    end
  end

  before { post "/kiosk/activate", params: { code: kiosk.issue_activation_code! } }

  def leave_by_email
    confirmed = identify_and_confirm("departures/by_email", "marie.curie@exemple.ch", tenant: acme)
    post "/kiosk/departures", params: { tenant: acme.public_id, token: confirmed["token"] }
    expect(response).to have_http_status(:created)
    response.parsed_body
  end

  it "rend la salutation et le badge n° 1234 à rendre" do
    body = leave_by_email
    expect(body["badge_number"]).to eq("1234")
    expect(body["greeting"]).to be_present
    expect(with_tenant(acme) { marie.reload.left_at }).to be_present
  end

  it "ne rend aucun numéro en mode « exos »" do
    acme.update!(badge_mode: "exos")
    expect(leave_by_email).to include("badge_number" => nil)
  end
end
