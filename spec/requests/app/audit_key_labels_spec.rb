# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-10, KIO-02. Robot zéro plantage du 28/11 (Journal en allemand) :
# « Kennung : first_name » — la clé d'un champ de formulaire s'affichait brute. Le serveur nomme, dans la langue de
# l'écran, la clé d'un champ (champ intégré ou de l'entité) et d'un type de visiteur cités par l'évènement.
RSpec.describe "Journal : clés de champ et de type nommées (ADM-10)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      type = VisitorType.install_defaults!.find { |t| t.key == "contractor" }
      type.form_fields.create!(key: "vehicle", kind: "text", requirement: "optional", label_i18n: { "fr" => "Véhicule", "de" => "Fahrzeug" })
      Seuil::Audit.record("form_field.updated", subject: type, after: { "key" => "first_name", "fields" => [ "requirement" ] })
      Seuil::Audit.record("form_field.created", subject: type, after: { "key" => "vehicle", "kind" => "text" })
      Seuil::Audit.record("visitor_type.created", subject: type, after: { "key" => "contractor" })
    end
  end

  it "nomme en allemand et en français la clé du champ intégré, du champ de l'entité et du type" do
    sign_in("b.keller")
    { "de" => %w[Vorname Fahrzeug Handwerker], "fr" => %w[Prénom Véhicule Intervenant] }.each do |locale, (standard, custom, type)|
      get "/app/audit_events", params: { locale: locale }, as: :json
      labels = response.parsed_body["events"].filter_map { |e| e["key_labels"] }.reduce({}, :merge)
      expect(labels).to include("first_name" => standard, "vehicle" => custom, "contractor" => type)
    end
  end

  it "nomme les points de rassemblement du rapport d'évacuation (contrôle du 28/11)" do
    site = create(:site, name: "Siège", tenants: [ acme ], assembly_points: [ { "key" => "parvis", "name_i18n" => { "fr" => "Parvis nord", "de" => "Vorplatz Nord" } } ])
    with_tenant(acme) do
      Seuil::Audit.record("evacuation.ended", subject: site, after: { "drill" => true, "report" => { "people" => 2, "points" => { "parvis" => 2, "" => 0 } } })
    end
    sign_in("b.keller")
    get "/app/audit_events", params: { locale: "de" }, as: :json
    event = response.parsed_body["events"].find { |e| e["action"] == "evacuation.ended" }
    expect(event["key_labels"]).to eq("parvis" => "Vorplatz Nord", "" => "Ohne Sammelplatz")
  end
end
