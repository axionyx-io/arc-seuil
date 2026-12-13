# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-01, VIS-08 (refonte visuelle 27/11, point 21, constat de la revue visuelle à 21h40) : une
# visite du jour dont l'heure prévue et la durée sont passées sans arrivée s'affichait « Attendue » dans Visites, la
# fiche et le registre. Le serveur, à SON heure (jamais celle du poste), marque ces visites « late » ; l'écran les dit
# « En retard ». La règle REC-01 ne change pas : la visite reste « expected » jusqu'au soir, puis « no_show ».
RSpec.describe "Visites en retard (REC-01)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:host_user) { User.find_by(login: "d.favre") || create(:user, login: "hote.retard", name: "Hôte Retard") }

  def visit_at(at, status: "expected", duration: 60)
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: at, duration_min: duration, status: status, host_user: host_user)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "V", last_name: "Retard#{at.to_i}"), status: status)
      visit
    end
  end

  before { map_groups!(acme) }

  it "marque en retard une visite attendue dont la plage est passée, jamais une visite à venir, en cours ni arrivée" do
    late = visit_at(3.hours.ago)
    ongoing = visit_at(30.minutes.ago)
    upcoming = visit_at(2.hours.from_now)
    arrived = visit_at(3.hours.ago, status: "arrived")
    sign_in("a.martin")

    get "/app/registry", params: { site: hall.public_id }, as: :json
    flags = response.parsed_body["rows"].to_h { |row| [ row["visit_id"], row["late"] ] }
    expect(flags).to eq(late.public_id => true, ongoing.public_id => false, upcoming.public_id => false, arrived.public_id => false)

    get "/app/visits/#{late.public_id}", as: :json
    expect(response.parsed_body["visit"]).to include("status" => "expected", "late" => true)
    get "/app/visits/#{upcoming.public_id}", as: :json
    expect(response.parsed_body["visit"]).to include("late" => false)
  end

  it "affiche « En retard » en FR, DE et EN" do
    { "fr" => "En retard", "de" => "Verspätet", "en" => "Late" }.each do |locale, label|
      text = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("app", "visits", "statuses", "late")
      expect(text).to eq(label), locale
    end
  end
end
