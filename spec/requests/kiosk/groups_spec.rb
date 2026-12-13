# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : groupes (KIO-10)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:group) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "group") } }

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:policy, kind: "safety", active: true) }
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
  end

  def arrive(participants)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: group.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Irène", last_name: "Joliot" }, participants_count: participants }
  end

  it "enregistre le responsable d'un groupe de 12 : un passage, aucune signature, e-mail à l'hôte sans pièce jointe" do
    expect(group).to have_attributes(group_visit: true, send_wifi: false, send_policy: false)
    arrive(12)
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      expect(CheckIn.count).to eq(1)
      expect(CheckIn.sole.visit.participants_count).to eq(12)
      expect(Signature.count).to eq(0)
      mail = HostMailer.with(check_in: CheckIn.sole).visitor_arrived.message
      expect(mail.text_part.decoded).to include("Groupe de 12 personnes")
      expect(mail.attachments).to be_empty
    end
  end

  it "exige un nombre de participants entre 1 et 500" do
    [ nil, 0, 501, "douze" ].each do |value|
      arrive(value)
      expect(response.parsed_body["fields"]).to include("participants_count"), value.inspect
    end
    with_tenant(acme) { expect(CheckIn.count).to eq(0) }
  end

  it "ignore le nombre de participants pour un type qui n'est pas un groupe" do
    group # installe les types de l’entité
    visitor = with_tenant(acme) { VisitorType.find_by!(key: "delivery") }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Irène", last_name: "Joliot" }, participants_count: 40 }
    expect(with_tenant(acme) { CheckIn.sole.visit.participants_count }).to eq(1)
  end
end
