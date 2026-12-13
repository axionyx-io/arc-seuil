# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-05, KIO-02 (audit neutre du 26/11, langues : un champ personnalisé n'avait qu'un libellé,
# saisi en français ; il restait en français à la borne en allemand et en anglais). L'administrateur saisit le libellé
# et les valeurs d'une liste dans chaque langue de l'interface ; ils sont enregistrés langue par langue.
RSpec.describe "Back-office : champ personnalisé en FR, DE et EN", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "enregistre le libellé et les valeurs d'une liste dans les trois langues" do
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") { click_link "Intervenant" }
    within("[data-testid='new-field']") do
      fill_in_advanced "Identifiant interne (proposé d'après le nom ; minuscules, chiffres, « _ »)", with: "vehicle"
      fill_in "Libellé (FR)", with: "Véhicule"
      fill_in "Libellé (DE)", with: "Fahrzeug"
      fill_in "Libellé (EN)", with: "Vehicle"
      select "Liste", from: "Type de champ"
      fill_in "Valeurs (séparées par des virgules)", with: "Voiture, Camionnette"
      fill_in "Valeurs (séparées par des virgules) (DE)", with: "Auto, Lieferwagen"
      fill_in "Valeurs (séparées par des virgules) (EN)", with: "Car, Van"
      click_button "Ajouter le champ"
    end
    within("[data-testid='form-fields']") { expect(page).to have_content("Véhicule") }
    field = with_tenant(acme) { VisitorType.find_by!(key: "contractor").form_fields.find_by!(key: "vehicle") }
    expect(field.label_i18n).to eq("fr" => "Véhicule", "de" => "Fahrzeug", "en" => "Vehicle")
    expect(field.options.map { |o| o["label_i18n"] }).to eq([ { "fr" => "Voiture", "de" => "Auto", "en" => "Car" },
                                                              { "fr" => "Camionnette", "de" => "Lieferwagen", "en" => "Van" } ])
  end
end
