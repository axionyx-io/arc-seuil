# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-16, REC-01, REC-04
# Audit neutre du 26/11 : « Une visite en attente d'approbation apparaît « Attendue » au registre avec un bouton
# « Arrivé » ». Elle y est dite « En attente d'approbation », et le poste d'accueil refuse son arrivée.
RSpec.describe "Registre : visite en attente d'approbation", :midday, :roles do # 1 h plus tard reste le même jour (CI de 23 h le 27/11 : rouge)
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let!(:participation) do
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.hour.from_now, status: VisitApproval::STATUS)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, last_name: "Enattente"))
    end
  end

  before { map_groups!(acme) }

  it "la dit en attente d'approbation et refuse son arrivée au poste d'accueil" do
    sign_in("a.martin")
    get "/app/registry", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"].pluck("status")).to eq([ VisitApproval::STATUS ])
    post "/app/check_ins", params: { site: hall.public_id, participation: participation.public_id }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(with_tenant(acme) { CheckIn.count }).to eq(0)
  end
end
