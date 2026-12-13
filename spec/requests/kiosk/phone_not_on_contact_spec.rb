# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, NOT-07, RGPD-01, V2-2 ; décision d'Axionyx de 23h18 (A) : un numéro tapé au kiosque
# appartient à la VISITE seulement ; aucune identification (rapprochement d'un sans-rendez-vous, « déjà venu·e ») ne
# l'écrit jamais sur la fiche du contact : ni sur une fiche sans numéro, ni sur une fiche qui en a un, ni sur une
# nouvelle fiche.
RSpec.describe "Kiosque : le téléphone tapé n'est jamais écrit sur la fiche du contact (décision 23h18)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) do
    with_tenant(acme) do
      type = VisitorType.install_defaults!.find { |t| t.key == "visitor" }
      type.form_fields.find_by!(key: "phone").update!(requirement: "optional") # le formulaire demande le téléphone
      type
    end
  end

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def walk_in(answers, returning: nil)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: answers, returning: returning, locale: "fr" }.compact
    expect(response).to have_http_status(:created), response.body
  end

  def contact(email, phone: nil)
    with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: email, phone: phone) }
  end

  it "sans rendez-vous, contact rapproché sans numéro : la fiche reste sans numéro" do
    marie = contact("marie@radium.example")
    walk_in({ first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "+41 79 000 11 22" })
    expect(with_tenant(acme) { [ CheckIn.sole.visitor_id, marie.reload.phone ] }).to eq([ marie.id, nil ])
  end

  it "sans rendez-vous, contact rapproché avec un numéro : la fiche garde le sien" do
    marie = contact("marie@radium.example", phone: "+41 21 555 55 55")
    walk_in({ first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "+41 79 000 11 22" })
    expect(with_tenant(acme) { marie.reload.phone }).to eq("+41 21 555 55 55")
  end

  it "nouveau contact : la fiche créée n'a pas le numéro tapé" do
    walk_in({ first_name: "Lise", last_name: "Meitner", email: "lise@fission.example", phone: "+41 79 000 11 22" })
    expect(with_tenant(acme) { CheckIn.sole.visitor.phone }).to be_nil
  end

  it "déjà venu·e : ni la fiche sans numéro ni celle qui en a un ne reçoivent le numéro tapé" do
    [ [ "sans@radium.example", nil ], [ "avec@radium.example", "+41 21 555 55 55" ] ].each do |email, phone|
      person = contact(email, phone: phone)
      with_tenant(acme) do
        visit = create(:visit, site: hall, scheduled_at: 3.days.ago, status: "left")
        create(:visit_visitor, visit: visit, visitor: person, status: "left")
        create(:check_in, visit: visit, visitor: person, site: hall, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour)
      end
      token = with_tenant(acme) { QrToken.returning(person, origin: "returning") }
      walk_in({ phone: "+41 79 000 11 22" }, returning: token)
      expect(with_tenant(acme) { person.reload.phone }).to eq(phone)
      with_tenant(acme) { CheckIn.where(left_at: nil).find_each { |c| ArrivalRecorder.depart!(c, origin: "desk") } }
    end
  end
end
