# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-10, SECU-06, ADM-08 (défaut du chantier du 27/11, recalage du jeu gelé du 28/11) : le
# journal et les signatures sont en AJOUT SEUL et gardent leurs dates réelles après un recalage (jamais réécrits) ;
# l'écran « Journal » le dit. Le serveur joint le dernier recalage de l'ENTITÉ (gel, recalage, jours), lu au journal
# lui-même ; rien sans recalage, rien d'une autre entité.
RSpec.describe "Journal : jeu de démonstration recalé", :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before { map_groups!(acme) }

  def recaled!(tenant, from, to, days)
    with_tenant(tenant) do
      Seuil::Audit.record(DemoDateShift::ACTION, subject: tenant, actor: DemoDateShift::ACTOR,
                                                 after: { "from" => from, "to" => to, "days" => days, "history_days" => 0 })
    end
  end

  it "joint le dernier recalage de l'entité, jamais celui d'une autre entité" do
    recaled!(globex, "2026-11-01T15:00:00+01:00", "2026-11-02T09:30:00+01:00", 1)
    sign_in("b.keller")
    get "/app/audit_events", as: :json
    expect(response.parsed_body).not_to have_key("demo_restored")

    recaled!(acme, "2026-11-12T15:00:00+01:00", "2026-11-15T09:30:00+01:00", 3)
    recaled!(acme, "2026-11-15T09:30:00+01:00", "2026-11-17T14:00:00+01:00", 2)
    get "/app/audit_events", as: :json
    expect(response.parsed_body["demo_restored"]).to eq("from" => "2026-11-12T15:00:00+01:00", "to" => "2026-11-17T14:00:00+01:00")
  end
end
