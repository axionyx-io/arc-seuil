# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : URG-01, URG-06, URG-07, NOT-07, VIS-08, V2-9, décision d'Axionyx du 02/12 23h18 (1) :
# le numéro tapé à la borne (gardé sur la VISITE, jamais sur la fiche) est visible par la réception, masqué en partie et
# marqué « saisi à la borne », sur la fiche de visite, la liste d'urgence (écran et PDF) et le rapport d'évacuation.
RSpec.describe "Numéro saisi à la borne visible sur la visite (décision 23h18)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) do
    with_tenant(acme) do
      Policy.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
      VisitorType.install_defaults!.find { |t| t.key == "visitor" }.tap { |type| type.form_fields.find_by!(key: "phone").update!(requirement: "optional") }
    end
  end
  let(:masked) { "+41 •• ••• •• 67" }

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ").gsub(/\s+/, " ")

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "079 123 45 67" } }
    raise "arrivée refusée : #{response.status}" unless response.status == 201
  end

  it "fiche de visite : numéro masqué, « saisi à la borne », jamais en clair" do
    visit = with_tenant(acme) { Visit.order(:id).last }
    sign_in("a.martin")
    get "/app/visits/#{visit.public_id}", as: :json
    row = response.parsed_body.dig("visit", "visitors").sole
    expect(row).to include("phone_masked" => masked, "phone_source" => "kiosk")
    expect(response.body).not_to include("791234567")
  end

  it "liste d'urgence (écran et PDF) et rapport d'évacuation : numéro de la visite, masqué, « saisi à la borne »" do
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    row = response.parsed_body["rows"].find { |r| r["visitor"].include?("Curie") }
    expect(row).to include("phone_masked" => masked, "phone_source" => "kiosk")
    expect(response.body).not_to include("791234567")
    get "/app/emergency.pdf", params: { site: hall.public_id }
    expect(pdf_text).to include(masked, "saisi à la borne")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    patch "/app/evacuations/#{id}/end", as: :json
    get "/app/evacuations/#{id}/report.pdf"
    expect(pdf_text).to include(masked, "saisi à la borne")
    expect(pdf_text).not_to include("791234567")
  end
end
