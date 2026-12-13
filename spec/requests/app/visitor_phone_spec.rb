# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10, NOT-07, SECU-06, ADM-10, V2-9, décision d'Axionyx du 02/12 23h18 (2) : champ
# « Téléphone » modifiable sur la fiche contact au back-office (réception et administrateur : visits.create_any), journalisé
# ancien → nouveau, masqués ; montré masqué au carnet. C'est la seule voie d'un numéro de fiche, donc d'un accord durable
# hors pré-annonce et import : saisi par l'accueil, la prochaine arrivée pré-annoncée propose la case des rappels.
RSpec.describe "Fiche contact : téléphone modifiable par l'accueil (décision 23h18)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:marie) { with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: nil) } }

  before { map_groups!(acme) }

  def update_phone(phone) = patch("/app/visitors/#{marie.public_id}", params: { visitor: { phone: phone } }, as: :json)

  it "l'accueil saisit le numéro : enregistré en E.164, montré masqué, journalisé masqué ; la pré-annonce propose alors les rappels" do
    sign_in("a.martin")
    update_phone("079 123 45 67")
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["visitor"]).to include("phone_masked" => "+41 •• ••• •• 67")
    expect(with_tenant(acme) { marie.reload.phone }).to eq("+41791234567")
    update_phone("079 765 43 21")
    events = with_tenant(acme) { AuditEvent.where(action: "visitor_book.phone_changed").order(:id).map(&:after_data) }
    expect(events).to eq([ { "from" => nil, "to" => "+41 •• ••• •• 67" }, { "from" => "+41 •• ••• •• 67", "to" => "+41 •• ••• •• 21" } ])
    expect(events.to_s).not_to include("791234567", "797654321")

    get "/app/visitors", as: :json
    expect(response.parsed_body["visitors"].find { |v| v["public_id"] == marie.public_id }).to include("phone_masked" => "+41 •• ••• •• 21")

    participation = with_tenant(acme) do
      create(:visit_visitor, visit: create(:visit, site: hall, scheduled_at: 30.minutes.from_now), visitor: marie)
    end
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") } } # « Est-ce bien vous ? » (lot A)
    expect(response.parsed_body.dig("sms", "reminders_offered")).to be(true)
  end

  it "refuse un numéro invalide (422) et un hôte sans droit sur la fiche partagée" do
    sign_in("a.martin")
    update_phone("pas un numéro")
    expect(response).to have_http_status(:unprocessable_content)
    sign_in("d.favre") # hôte : ne voit pas la fiche du carnet partagé → 404 (décision 02h58)
    update_phone("079 123 45 67")
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { marie.reload.phone }).to be_nil
  end
end
