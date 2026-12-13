# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-09 (audit neutre du 26/11 : une visite FUTURE annulée, le 18/12, était rangée dans
# « Passées »). Une visite annulée reste dans « À venir » tant que sa date n'est pas passée (statut « Annulée »
# affiché), puis rejoint « Passées ».
RSpec.describe "Mes visites : onglet d'une visite annulée", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "range une annulée future dans « À venir » et une annulée d'hier dans « Passées »" do
    sign_in("d.favre")
    favre = User.find_by!(login: "d.favre")
    future, past = with_tenant(acme) do
      [ create(:visit, site: site, host_user: favre, status: "cancelled", scheduled_at: 20.days.from_now, cancelled_at: Time.current),
        create(:visit, site: site, host_user: favre, status: "cancelled", scheduled_at: 1.day.ago, cancelled_at: 2.days.ago) ]
    end
    ids = %w[upcoming past].to_h do |tab|
      get "/app/visits", params: { tab: tab }
      [ tab, response.parsed_body["visits"].pluck("public_id") ]
    end
    expect(ids).to eq("upcoming" => [ future.public_id ], "past" => [ past.public_id ])
  end
end
