# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-01, KIO-13, KIO-15. (ordre d'Axionyx du 28/11, lot C) : un refus du serveur
# pendant le parcours affichait au visiteur le texte du back-office (« Vous n'avez pas les droits pour cette action. »).
# Borne révoquée pendant le parcours (401) : la tablette rouvre l'écran d'activation, qui dit au visiteur de s'adresser à
# l'accueil. Démarche refusée par l'entité (403, « visiteurs attendus uniquement » activé pendant le parcours) : texte de
# la borne. Jamais un texte du back-office.
RSpec.describe "Kiosque : un refus du serveur pendant le parcours dit un texte de borne", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def open_kiosk
    activate_kiosk(kiosk)
    expect(page).to have_css("[data-testid='action-choice']")
  end

  def shot(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/refus-#{name}.png").to_s, scale: "css") }
  end

  def expect_no_back_office_text
    expect(page).to have_no_content("Vous n'avez pas les droits").and have_no_content("avec votre compte")
  end

  # V2-3 : la recherche par nom est remplacée par l'adresse e-mail validée par un bouton.
  it "borne révoquée pendant le parcours : la validation de l'e-mail rouvre l'écran d'activation, « Adressez-vous à l'accueil »" do
    open_kiosk
    click_button "J'ai un rendez-vous"
    kiosk.revoke!
    identify_by_email("marie.curie@exemple.ch")
    expect(page).to have_css("[data-testid='activation-card']")
    expect(page).to have_css("[data-testid='activation-visitor']", text: "Vous êtes visiteur ? Adressez-vous à l'accueil.")
    expect(page).to have_current_path("/kiosk/activate")
    shot("borne-revoquee")
    expect_no_back_office_text
  end

  it "« visiteurs attendus uniquement » activé pendant le parcours : la recherche de l'hôte dit le texte de la borne" do
    open_kiosk
    click_button "Je n'ai pas de rendez-vous"
    click_button "Visiteur"
    fill_in "Prénom", with: "Marie"
    fill_in "Nom", with: "Curie"
    click_button "Continuer"
    link = site.site_tenant_for(acme)
    link.update!(settings: link.site_settings.merge(expected_only: true).to_h)
    fill_in "host-query", with: "Kel"
    expect(page).to have_css("[data-testid='load-failed']", text: "Sans rendez-vous ? Adressez-vous à l'accueil.")
    shot("attendus-uniquement")
    expect_no_back_office_text
  end
end
