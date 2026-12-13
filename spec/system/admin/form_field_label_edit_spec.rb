# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-05 (champs du formulaire par type, libellés par langue), KIO-02.
# (ordre d'Axionyx du 28/11, lot C) : le libellé d'un champ personnalisé déjà créé (et ses traductions DE/EN) ne se
# modifiait pas ; les champs créés avant b53f5f64 restaient en français à la borne en allemand et en anglais.
# L'administrateur ouvre « Modifier le libellé » sur la ligne du champ, saisit DE et EN ; la clé et les réponses déjà
# saisies ne changent pas ; la borne en allemand affiche le nouveau libellé.
RSpec.describe "Back-office : libellé d'un champ existant modifiable en FR, DE, EN", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:contractor) { with_tenant(acme) { VisitorType.find_by!(key: "contractor") } }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      # Champ créé avant b53f5f64 : libellé en français seulement, et une réponse déjà saisie à la borne.
      VisitorType.find_by!(key: "contractor").update!(flow: %w[identity host form summary]) # arrivée enregistrée au récapitulatif
      VisitorType.find_by!(key: "contractor").form_fields.create!(key: "vehicle", kind: "text", requirement: "optional",
                                                                  label_i18n: { "fr" => "Véhicule" })
    end
  end

  def edit_label_in_back_office
    sign_in_through_ui("b.keller")
    click_link "Types de visiteurs"
    within("[data-testid='visitor-types']") { click_link "Intervenant" }
    within("[data-testid='form-fields'] tr[data-field='vehicle']") { click_button "Modifier le libellé" }
    within("[data-testid='field-label-edit']") do
      expect(find_field("Libellé (FR)").value).to eq("Véhicule")
      fill_in "Libellé (FR)", with: "Véhicule sur site"
      fill_in "Libellé (DE)", with: "Fahrzeug vor Ort"
      fill_in "Libellé (EN)", with: "Vehicle on site"
      click_button "Enregistrer le libellé"
    end
  end

  def reach_form_at_german_kiosk
    activate_kiosk(create(:kiosk, site: site))
    click_button "Deutsch"
    click_button "Ich habe keinen Termin"
    click_button "Handwerker"
    fill_in "Vorname", with: "Lise"
    fill_in "Nachname", with: "Meitner"
    click_button "Weiter"
    fill_in "host-query", with: "Kel"
    click_button "Beat Keller"
  end

  it "modifie le libellé DE/EN sans changer la clé ni les réponses, et la borne en allemand l'affiche" do
    edit_label_in_back_office
    expect(page).to have_css("[role='status']", text: "Modifications enregistrées.")
    within("[data-testid='form-fields']") { expect(page).to have_css("tr[data-field='vehicle']", text: "Véhicule sur site") }
    field = with_tenant(acme) { contractor.form_fields.find_by!(key: "vehicle") }
    expect(field.label_i18n).to eq("fr" => "Véhicule sur site", "de" => "Fahrzeug vor Ort", "en" => "Vehicle on site")
    expect(field).to have_attributes(kind: "text", requirement: "optional")
    expect_accessible("Fiche du type, libellé du champ modifié")

    Capybara.reset_sessions!
    reach_form_at_german_kiosk
    expect(page).to have_field("Fahrzeug vor Ort", type: "text")
    fill_in "Fahrzeug vor Ort", with: "VD 123"
    click_button "Weiter"
    expect(page).to have_css("[data-testid='summary']")
    expect(with_tenant(acme) { CheckIn.sole.answers }).to include("vehicle" => "VD 123") # réponse rangée sous la même clé
  end
end
