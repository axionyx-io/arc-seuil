# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-05, KIO-02. (ordre d'Axionyx du 28/11, lot C) : le libellé d'un champ
# existant se modifie en FR/DE/EN (et les libellés des valeurs d'une liste) sans changer la clé, le type, l'exigence
# ni les valeurs enregistrées ; les réponses déjà saisies restent rangées sous la même clé ; journalisé.
RSpec.describe "Back-office : libellé d'un champ existant (ADM-05)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "contractor" } } }
  let!(:field) do
    with_tenant(acme) do
      type.form_fields.create!(key: "vehicle", kind: "list", requirement: "optional", label_i18n: { "fr" => "Véhicule" },
                               options: [ { "value" => "car", "label_i18n" => { "fr" => "Voiture" } },
                                          { "value" => "van", "label_i18n" => { "fr" => "Camionnette" } } ])
    end
  end

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  it "change les libellés FR/DE/EN et ceux des valeurs, jamais la clé, le type, l'exigence ni les valeurs" do
    patch "/app/admin/visitor_types/#{type.public_id}/form_fields/vehicle", as: :json, params: { form_field: {
      label_i18n: { fr: "Véhicule sur site", de: "Fahrzeug", en: "Vehicle" },
      options: [ { value: "car", label_i18n: { fr: "Voiture", de: "Auto", en: "Car" } },
                 { value: "van", label_i18n: { fr: "Camionnette", de: "Lieferwagen", en: "Van" } } ]
    } }
    expect(response).to have_http_status(:ok)
    field.reload
    expect(field).to have_attributes(key: "vehicle", kind: "list", requirement: "optional")
    expect(field.label_i18n).to eq("fr" => "Véhicule sur site", "de" => "Fahrzeug", "en" => "Vehicle")
    expect(field.options.pluck("value")).to eq(%w[car van])
    expect(with_tenant(acme) { I18n.with_locale(:de) { field.option_label("van") } }).to eq("Lieferwagen")
    expect(with_tenant(acme) { AuditEvent.where(action: "form_field.updated").last.after_data["fields"] }).to include("label_i18n", "options")
  end

  it "refuse un libellé sans français, sans rien changer" do
    patch "/app/admin/visitor_types/#{type.public_id}/form_fields/vehicle", as: :json, params: { form_field: { label_i18n: { de: "Fahrzeug" } } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(field.reload.label_i18n).to eq("fr" => "Véhicule")
  end
end
