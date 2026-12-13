# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, ADM-05 (refonte visuelle 27/11, point 21 « rien de technique », tour du CDC) : créer un
# type de visiteur ou un champ demandait une « Clé technique » au format imposé. L'identifiant interne est proposé
# d'après le nom saisi ; l'administrateur n'a plus qu'à nommer, et peut toujours corriger l'identifiant.
RSpec.describe "Back-office : identifiant interne proposé (ADM-04, ADM-05)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:key_label) { "Identifiant interne (proposé d'après le nom ; minuscules, chiffres, « _ »)" }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "crée un type et un champ en ne saisissant que leur nom" do
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    fill_in "Nom du type (FR)", with: "Prestataire Électricité"
    expect(advanced_key_field(key_label).value).to eq("prestataire_electricite")
    click_button "Créer le type"
    expect(page).to have_css("[data-testid='visitor-type-edit'] h1", text: "Prestataire Électricité")

    within("[data-testid='new-field']") do
      fill_in "Libellé (FR)", with: "Numéro de badge"
      expect(advanced_key_field(key_label).value).to eq("numero_de_badge")
      click_button "Ajouter le champ"
    end
    within("[data-testid='form-fields']") { expect(page).to have_content("Numéro de badge") }
    expect(with_tenant(acme) { VisitorType.find_by!(key: "prestataire_electricite").form_fields.exists?(key: "numero_de_badge") }).to be(true)
  end
end
