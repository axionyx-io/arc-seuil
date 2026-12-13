# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13 × V2-1 (décision d'Axionyx du 02/12 23h35, bloquant d'intégration C-I1 d'Axionyx),
# URG-01, URG-05. Tout champ ajouté par le lot C à CrossTenant::Emergency::Row (badge_number) a la valeur nil par défaut :
# une ligne construite avec les seuls champs de base (ligne « staff » du lot A, employé déclaré sans passage ni badge) se
# construit, se sert en JSON et s'imprime dans le PDF de la liste d'urgence (lu) sans erreur, « — » dans la colonne
# « Badge n° ». Décision 23h44 : la VRAIE ligne « staff » du lot A n'a pas d'heure d'arrivée (arrived_at nil, aucun
# passage) : heure affichée « — » à l'écran, en JSON (null) et dans le PDF. Même règle pour les lignes du registre et de
# « Sur site » (CrossTenant::SiteRegistry).
RSpec.describe "Liste d'urgence : ligne sans numéro de badge (défaut nil, « — »)", :roles do
  let(:acme) { create(:tenant, :acme, badge_mode: "number") }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  # Champs de base seulement, comme la ligne « staff » du lot A (aucun badge_number).
  def staff_row
    CrossTenant::Emergency::Row.new(tenant_name: "Acme SA", check_in_id: "staff-1", visitor_name: "Émile Gardien", company: "Logistique",
                                    host_name: nil, arrived_at: nil, left_at: nil, participants: 1, entrance: nil,
                                    mark_point: nil, marked_at: nil, marked_by: nil, kind: "staff", people: 1)
  end

  before { map_groups!(acme) }

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ")

  it "construit les lignes sans numéro de badge (registre, « Sur site », urgence) : nil par défaut" do
    expect(staff_row.badge_number).to be_nil
    base = CrossTenant::SiteRegistry::PresenceRow.members - %i[badge_number badge_duplicate]
    presence = CrossTenant::SiteRegistry::PresenceRow.new(**base.index_with { nil })
    expect([ presence.badge_number, presence.badge_duplicate ]).to eq([ nil, false ])
    registry = CrossTenant::SiteRegistry::Row.new(**(CrossTenant::SiteRegistry::Row.members - %i[badge_number]).index_with { nil })
    expect(registry.badge_number).to be_nil
  end

  it "sert la ligne en JSON et l'imprime dans le PDF lu, « — » dans la colonne « Badge n° »", :aggregate_failures do
    allow(CrossTenant::Emergency).to receive(:roster).and_return([ staff_row ])
    sign_in("c.rossi")
    get "/app/emergency", params: { site: site.public_id }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["rows"].sole).to include("visitor" => "Émile Gardien", "badge_number" => nil, "arrived_at" => nil)
    get "/app/emergency.pdf", params: { site: site.public_id }
    expect(response).to have_http_status(:ok)
    expect(pdf_text).to include("Badge n°", "Émile Gardien", "—")
    expect(pdf_text.scan("—").size).to be >= 2 # numéro de badge et heure d'arrivée
  end
end
