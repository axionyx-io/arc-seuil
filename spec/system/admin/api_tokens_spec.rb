# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-08 (jetons de l'API par entité, ADR-0020), SECU-06 ; interface étape 3 (ADR-0027). Le jeton
# n'est montré qu'une fois, dans un panneau qui prend le focus ; il fonctionne ; la liste ne le montre jamais ; la
# révocation est confirmée. L'écran n'existe que pour qui gère le paramétrage.
RSpec.describe "Back-office : jetons d'API", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "crée un jeton montré une seule fois, utilisable, puis le révoque" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Jetons d'API" }
    fill_in "Nom de l'outil", with: "Intranet"
    fill_in "Expire le", with: "2027-11-01"
    click_button "Créer le jeton"
    expect(page).to have_css("[data-testid='api-token-issued']:focus")
    token = find("[data-testid='api-token-value']").value
    expect(token).to start_with("seuil_")
    record = with_tenant(acme) { ApiToken.find_by!(name: "Intranet") }
    expect([ record.token_digest, record.expires_at.to_date ]).to eq([ ApiToken.digest_token(token), Date.new(2027, 11, 1) ])

    click_button "J'ai rangé le jeton"
    expect(page).to have_no_css("[data-testid='api-token-issued']")
    expect(page).not_to have_content(token)
    row = find("[data-token='#{record.public_id}']")
    expect(row).to have_css("[data-state='active']", text: "Actif")

    accept_confirm { row.click_button("Révoquer") }
    expect(page).to have_css("[data-token='#{record.public_id}'] [data-state='revoked']", text: "Révoqué")
    expect(record.reload.revoked_at).to be_present
  end

  it "n'apparaît pas dans le menu d'un hôte" do
    sign_in_through_ui("d.favre")
    expect(page).to have_css("nav.sidebar")
    expect(page).to have_no_link("Jetons d'API")
  end

  # Revue du 12/11 (T16) : une adresse tapée à la main par un rôle qui n'a pas l'écran dans son menu affiche un refus
  # clair, sans le formulaire ni un message brut (jetons d'API, liste de surveillance pour la réception).
  it "montre à la réception un refus clair sur les écrans hors de son rôle, sans formulaire" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    %w[admin/api_tokens watchlist admin/sites].each do |screen|
      visit "/app#/#{screen}"
      expect(page).to have_css("[data-testid='forbidden']", text: "Cet écran n'est pas accessible avec votre rôle.")
      expect(page).to have_no_field("Nom de l'outil")
      expect(page).to have_no_content("Une erreur est survenue")
    end
    visit "/app#/registry" # écran de son rôle : affiché normalement
    expect(page).to have_no_css("[data-testid='forbidden']")
  end
end
