# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-04 (audit neutre du 26/11, écrans techniques : le PDF d'export des données d'une personne
# était écrit en clés anglaises, « first_name : », « arrived_at : », « status : left »). Les champs et les valeurs
# codées sont traduits dans la langue de l'export ; le JSON, lui, garde les clés et fait foi.
RSpec.describe SubjectExportPdf do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  def pdf_text(body) = PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join("\n")

  it "écrit des libellés lisibles, en français et en anglais, sans clé technique" do
    data = with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example")
      visit = create(:visit, site: site, status: "left")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "left")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 2.hours.ago, left_at: 1.hour.ago)
      DataSubject.new(visitor).export
    end
    fr = I18n.with_locale(:fr) { pdf_text(described_class.new(data).render) }
    expect(fr).to include("Prénom : Marie", "Arrivée :", "Statut : Partie")
    expect(fr).not_to match(/\b(first_name|last_name|arrived_at|left_at|status|origin) :/)
    en = I18n.with_locale(:en) { pdf_text(described_class.new(data).render) }
    expect(en).to include("First name : Marie", "Status : Left")
  end
end
