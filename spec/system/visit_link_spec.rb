# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Lien visiteur : page publique Vue (SECU-09)", type: :system do
  let(:acme) { create(:tenant, :acme) }

  it "affiche le résumé minimal de la visite pour un lien valide" do
    visit_record = with_tenant(acme) { create(:visit, site: create(:site, name: "Acme — siège", tenants: [ acme ])) }
    _, token = with_tenant(acme) { VisitLink.issue!(visit: visit_record, purpose: "sign") }
    visit "/visit/#{token}"
    expect(page).to have_css("[data-testid='tenant-name']", text: "Acme SA")
    expect(page).to have_content("Signature du règlement à l'avance")
    expect(page).to have_content("Acme — siège")
  end
end
