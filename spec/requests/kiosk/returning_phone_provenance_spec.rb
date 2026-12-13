# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : V2-2, V2-9, URG-07, NOT-07. Revue de la pose A+B (AB-M1, décision d'Axionyx du 03/12 06h24),
# puis règle tranchée par Axionyx le 07/12 15h54 (décision du 02/12 23h18, portée par E6) : la fiche « déjà venu » ne
# prête JAMAIS son numéro. Le numéro de la visite est celui tapé à la borne (source « kiosk »), qu'il y ait ou non un
# numéro sur la fiche ; rien de tapé : aucun numéro sur la visite (jamais celui de la fiche comme « saisi à la borne »).
RSpec.describe "Kiosque : « déjà venu » et provenance du numéro de la visite (AB-M1)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) do
    with_tenant(acme) do
      Policy.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
      VisitorType.install_defaults!.find { |t| t.key == "visitor" }.tap { |type| type.form_fields.find_by!(key: "phone").update!(requirement: "optional") }
    end
  end

  def camille(phone)
    with_tenant(acme) do
      create(:visitor, first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil", email: "camille.exempla@exemple.ch", phone: phone).tap do |visitor|
        visit = create(:visit, site: hall, scheduled_at: 1.day.ago, status: "left")
        create(:visit_visitor, visit: visit, visitor: visitor, status: "left")
        create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: 1.day.ago, left_at: 1.day.ago + 1.hour)
      end
    end
  end

  # « Je suis déjà venu·e », « C'est bien moi », puis l'arrivée sans rendez-vous (numéro éventuellement tapé).
  def returning_walk_in(typed_phone: nil)
    post "/kiosk/returning", params: { tenant: acme.public_id, email: "camille.exempla@exemple.ch", locale: "fr" }
    post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: response.parsed_body.dig("candidates", 0, "ref"), locale: "fr" }
    token = response.parsed_body.fetch("token")
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       returning: token, answers: typed_phone ? { phone: typed_phone } : {}, locale: "fr" }
    expect(response).to have_http_status(:created)
    with_tenant(acme) { VisitVisitor.where(status: "arrived").sole }
  end

  def emergency_row
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    response.parsed_body["rows"].find { |r| r["visitor"].include?("Exempla") }
  end

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "fiche AVEC numéro, rien de tapé : la visite n'a aucun numéro « saisi à la borne », ni à l'écran ni au PDF" do
    camille("+41790000000")
    participation = returning_walk_in
    expect([ participation.sms_phone, participation.sms_phone_source ]).to eq([ nil, nil ])
    expect(emergency_row).to include("phone_masked" => nil, "phone_source" => nil)
    get "/app/emergency.pdf", params: { site: hall.public_id }
    text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ")
    expect(text).to include("Exempla")
    expect(text).not_to include("saisi à la borne")
  end

  it "fiche AVEC numéro + numéro tapé : c'est le numéro TAPÉ qui est celui de la visite, source « kiosk »" do
    visitor = camille("+41790000000")
    participation = returning_walk_in(typed_phone: "079 123 45 67")
    expect([ participation.sms_phone, participation.sms_phone_source ]).to eq([ "+41791234567", "kiosk" ])
    expect(emergency_row).to include("phone_masked" => "+41 •• ••• •• 67", "phone_source" => "kiosk")
    expect(with_tenant(acme) { visitor.reload.phone }).to eq("+41790000000") # la fiche garde son numéro
  end

  it "fiche SANS numéro + numéro tapé : gardé sur la visite, source « kiosk » ; la fiche reste sans numéro" do
    visitor = camille(nil)
    participation = returning_walk_in(typed_phone: "079 123 45 67")
    expect([ participation.sms_phone, participation.sms_phone_source ]).to eq([ "+41791234567", "kiosk" ])
    expect(emergency_row).to include("phone_masked" => "+41 •• ••• •• 67", "phone_source" => "kiosk")
    expect(with_tenant(acme) { visitor.reload.phone }).to be_nil
  end
end
