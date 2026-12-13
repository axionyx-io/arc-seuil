# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Registre papier de secours (DISP-04) : feuille vierge par site, dans la langue choisie, sans aucune donnée de visiteur.
RSpec.describe "Registre papier de secours (DISP-04)", :roles do
  let(:acme) { create(:tenant, :acme, locales: %w[fr de en]) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ").squeeze(" ")

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: "Marie", last_name: "Curie")) }
  end

  it "imprime une feuille vierge du site, avec les colonnes, les consignes et la durée de conservation, sans visiteur" do
    sign_in("a.martin")
    get "/app/registry/paper", params: { site: hall.public_id }
    expect(response.media_type).to eq("application/pdf")
    expect(pdf_text).to include("Registre de secours des visiteurs", "Acme SA — Hall commun", "Badge n°", "Règlement lu et accepté",
                                "#{RetentionRule::DEFAULTS.fetch('visits')} jours")
    expect(pdf_text).not_to include("Curie", "Globex")
    expect(PDF::Reader.new(StringIO.new(response.body)).page_count).to eq(1)
  end

  it "suit la langue demandée parmi celles de l'entité, sinon celle de la session" do
    sign_in("a.martin")
    get "/app/registry/paper", params: { site: hall.public_id, locale: "de" }
    expect(pdf_text).to include("Notfall-Besucherregister", "Hausordnung gelesen")
    get "/app/registry/paper", params: { site: hall.public_id, locale: "it" }
    expect(pdf_text).to include("Registre de secours des visiteurs")
  end

  it "est refusée à un hôte et ne sert jamais un site d'une autre entité" do
    sign_in("d.favre")
    get "/app/registry/paper", params: { site: hall.public_id }
    expect(response).to have_http_status(:forbidden)
    other = create(:site, name: "Globex seul", tenants: [ globex ])
    sign_in("a.martin")
    get "/app/registry/paper", params: { site: other.public_id }
    expect(response).to have_http_status(:not_found)
  end
end
