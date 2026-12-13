# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07 (l'accord SMS est au choix du VISITEUR : l'hôte ne le pose jamais à sa place).
RSpec.describe "Back-office : l'hôte ne choisit pas les SMS du visiteur (NOT-07)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }

  before { map_groups!(acme) }

  it "ignore un choix « sms » envoyé par l'hôte à la pré-annonce : aucune participation n'accepte les SMS" do
    sign_in("a.martin")
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 10:30") },
                                  visitors: [ { first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "079 123 45 67", sms: true, sms_opt_in: true } ] }
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      expect(VisitVisitor.sole.sms_opt_in).to be(false)
      expect(VisitVisitor.sole.visitor.phone).to be_present # le numéro saisi reste une coordonnée, sans accord
      expect(AuditEvent.where(action: "visit.sms_consent")).to be_empty
    end
  end
end
