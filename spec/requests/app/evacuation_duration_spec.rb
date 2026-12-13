# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-06 (audit neutre du 26/11 : des évacuations de 10, 27 et 59 secondes étaient toutes
# affichées « 1 min » ; l'arrondi par excès cachait la durée réelle d'un exercice court). Le rapport PDF donne les
# secondes sous une minute, minutes et secondes au-delà.
RSpec.describe "Rapport post-évacuation : durée lisible", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }

  def pdf_text(body) = PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join("\n")

  before { map_groups!(acme) }

  def drill_lasting(seconds)
    sign_in("c.rossi")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    travel seconds.seconds
    patch "/app/evacuations/#{id}/end", as: :json
    get "/app/evacuations/#{id}/report.pdf"
    pdf_text(response.body)
  end

  it "écrit « 27 s » pour 27 secondes et « 2 min 05 s » pour 125 secondes, jamais « 1 min »" do
    short = travel_to(Time.current.change(usec: 0)) { drill_lasting(27) }
    expect(short).to include("Durée : 27 s")
    expect(short).not_to include("1 min")
    travel_to(1.day.from_now.change(usec: 0)) { expect(drill_lasting(125)).to include("Durée : 2 min 05 s") }
  end
end
