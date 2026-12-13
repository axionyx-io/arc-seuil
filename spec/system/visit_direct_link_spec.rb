# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-08, VIS-09, DISP-02. Geste d'Axionyx du 28/11 (22h17-22h20, pile :7900) : juste
# après la connexion, l'ouverture d'une fiche de visite par son adresse a montré « Fiche introuvable » (journal :
# GET /app/visits/undefined → 404). Connexion puis ouverture DIRECTE de #/visits/<id> : la fiche s'affiche, et aucune
# requête n'est jamais faite avec un identifiant « undefined ».
RSpec.describe "Fiche de visite ouverte par son adresse juste après la connexion", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  def requested
    @requested ||= []
  end

  it "connexion, puis lien direct rechargé : fiche affichée ; jamais /app/visits/undefined" do
    page.driver.with_playwright_page { |pw| pw.on("request", ->(req) { requested << req.url }) }
    sign_in_through_ui("b.keller")
    record = with_tenant(acme) do
      type = VisitorType.find_by(key: "visitor") || VisitorType.install_defaults!.first
      create(:visit, site: site, visitor_type: type, scheduled_at: 2.days.from_now, host_user: User.find_by!(login: "b.keller"))
    end
    find("[data-testid='signed-in']") # application chargée, page d'accueil
    visit "/app?locale=fr#/visits/#{record.public_id}" # rechargement complet sur le lien direct, comme le robot du geste
    expect(page).to have_css("[data-testid='visit-detail']")
    expect(page).to have_no_content("introuvable")
    expect(requested.grep(%r{/app/visits/undefined})).to eq([])
  end
end
