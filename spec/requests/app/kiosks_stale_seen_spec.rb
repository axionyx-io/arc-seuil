# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-11, KIO-01 (recalage du jeu de démonstration gelé, décision du 28/11) : dans le
# jeu gelé, les tablettes de test sont révoquées avant le gel ; après un recalage, l'écran « Bornes » ne dit jamais
# « hors ligne depuis … » d'une borne révoquée ou jamais activée (seulement « révoquée » ou « non activée »), et l'alerte
# des présents ne cite qu'une borne ACTIVE. Seule une borne active ancienne dit sa dernière activité réelle.
RSpec.describe "Bornes : jamais « vue il y a N jours » pour une borne révoquée ou jamais activée", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "ne donne une date de dernière activité que pour une borne active" do
    revoked = create(:kiosk, :activated, site: site, name: "Révoquée", last_seen_at: 3.days.ago)
    revoked.revoke!
    create(:kiosk, site: site, name: "Jamais activée", last_seen_at: 3.days.ago)
    create(:kiosk, :activated, site: site, name: "Active ancienne", last_seen_at: 3.days.ago)
    sign_in("b.keller")
    get "/app/kiosks"
    rows = response.parsed_body["kiosks"].index_by { |k| k["name"] }
    expect(rows.transform_values { |k| [ k["active"], k["offline_since"].present? ] })
      .to eq("Révoquée" => [ false, false ], "Jamais activée" => [ false, false ], "Active ancienne" => [ true, true ])
    expect(rows["Révoquée"]["revoked_at"]).to be_present
    expect(Kiosk.offline_alerts(site).map(&:name)).to all(eq("Active ancienne"))
  end
end
