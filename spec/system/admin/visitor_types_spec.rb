# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : types de visiteurs et champs (ADM-04, ADM-05)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  # Champs (ADM-05) : ils s'appliquent tout de suite, sans « Publier ».
  it "rend un champ obligatoire et ajoute un champ liste ; la liste des types résume le parcours" do
    sign_in_through_ui("b.keller")

    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") do
      expect(page).to have_content("Groupe").and have_content("Identité → Hôte → Formulaire → Récapitulatif")
      click_link "Intervenant"
    end
    expect(page).to have_css("[data-testid='fields-live']")
    within("[data-field='phone']") { find("select").select("Obligatoire") }
    expect(page).to have_content("Modifications enregistrées.")
    within("[data-testid='new-field']") do
      fill_in_advanced "Identifiant interne (proposé d'après le nom ; minuscules, chiffres, « _ »)", with: "vehicle"
      fill_in "Libellé (FR)", with: "Véhicule"
      select "Liste", from: "Type de champ"
      fill_in "Valeurs (séparées par des virgules)", with: "Voiture, Camionnette"
      click_button "Ajouter le champ"
    end
    within("[data-testid='form-fields']") { expect(page).to have_content("Véhicule") }

    stored = with_tenant(acme) do
      contractor = VisitorType.find_by!(key: "contractor")
      [ contractor.form_fields.find_by!(key: "phone").requirement, contractor.form_fields.find_by!(key: "vehicle").option_values ]
    end
    expect(stored).to eq([ "required", %w[option_1 option_2] ])
  end

  # Parcours d'un type (ADM-04) : réglé dans l'onglet Parcours du Studio (V2-14, réécrit le 07/12 depuis l'ancien bloc à
  # cases de la fiche) ; la liste des types montre le parcours PUBLIÉ. Attend la coquille du Studio (lot 4).
  it "retire l'écran Formulaire du parcours d'un type dans le Studio ; publié, la liste des types le montre" do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    sign_in_through_ui("b.keller")
    open_studio_journey("Intervenant")
    choose_station("Formulaire")
    find("[data-testid='journey-remove']").click
    save_and_publish_journey

    click_link "Types de visiteurs"
    within("[data-testid='visitor-types'] tr", text: "Intervenant") do
      expect(page).to have_content("Identité → Hôte → Règlement à signer → Points de sécurité à confirmer → Récapitulatif")
    end
    served = with_tenant(acme) { JourneyVersion.latest_frozen_for(VisitorType.find_by!(key: "contractor")).document }
    expect(Journey::Published::Source.new(document: served, version: nil).steps).to eq(%w[identity host policy tasks summary])
  end
end
