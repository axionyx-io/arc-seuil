# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-06 (journal d'audit). Revue du 12/11 (T19) : la copie hors ligne de la liste d'urgence,
# relue par le poste toutes les 15 min, écrivait un « export.created » à chaque fois et noyait le journal (210 lignes
# sur 384). Action distincte, au plus une ligne par compte et par site sur 15 min, masquée par défaut dans le journal ;
# un export voulu par l'utilisateur reste tracé à chaque fois ; rien n'est réécrit (ajout seul).
RSpec.describe "Journal : copie hors ligne de la liste d'urgence (SECU-06)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall) }
  end

  def actions = CrossTenant::AuditTrail.events_for(acme).map(&:action)

  it "écrit au plus une ligne « emergency.offline_copy » par compte et par site sur 15 min, et un export à chaque demande" do
    sign_in("a.martin")
    travel_to(Time.zone.parse("2026-11-12 10:00")) do
      3.times { get "/app/emergency.pdf", params: { site: hall.public_id, offline: 1 } }
      travel 16.minutes
      get "/app/emergency.pdf", params: { site: hall.public_id, offline: 1 }
      2.times { get "/app/emergency.pdf", params: { site: hall.public_id } }
    end
    expect(actions.tally.slice("emergency.offline_copy", "export.created")).to eq("emergency.offline_copy" => 2, "export.created" => 2)
  end

  it "masque les copies automatiques par défaut et les montre sur demande ou sur leur action" do
    sign_in("a.martin")
    get "/app/emergency.pdf", params: { site: hall.public_id, offline: 1 }
    get "/app/emergency.pdf", params: { site: hall.public_id }
    delete "/app/session"
    sign_in("b.keller")
    listed = lambda do |params = {}|
      get "/app/audit_events", params: params, as: :json
      response.parsed_body["events"].map { |event| event["action"] }
    end
    default = listed.call
    expect([ default.include?("export.created"), default.include?("emergency.offline_copy") ]).to eq([ true, false ])
    expect(listed.call(automatic: "1")).to include("export.created", "emergency.offline_copy")
    expect(listed.call(action_name: "emergency.offline_copy").uniq).to eq([ "emergency.offline_copy" ])
  end
end
