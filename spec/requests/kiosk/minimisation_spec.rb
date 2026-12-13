# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-05 (minimisation : seuls les champs nécessaires au type de visiteur sont demandés). Le
# kiosque ne reçoit, pour chaque type, que SES champs non masqués ; une réponse à un champ masqué, d'un autre type ou
# inconnu n'est jamais enregistrée (FormAnswers, spec/services/form_answers_spec.rb).
RSpec.describe "Kiosque : minimisation des champs par type (RGPD-05)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  it "ne demande que les champs du type choisi, jamais un champ masqué ni celui d'un autre type" do
    types = with_tenant(acme) do
      visitor, contractor = VisitorType.install_defaults!.first(2)
      contractor.form_fields.create!(key: "company_badge", kind: "text", requirement: "required", label_i18n: { "fr" => "N° de badge" })
      visitor.form_fields.create!(key: "internal_note", kind: "text", requirement: "hidden", label_i18n: { "fr" => "Note interne" })
      { visitor: visitor, contractor: contractor }
    end
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    get "/kiosk/state"
    fields = response.parsed_body["tenants"].first["visitor_types"].to_h { |t| [ t["public_id"], t["fields"].pluck("key") ] }
    expect(fields[types[:visitor].public_id]).not_to include("internal_note", "company_badge")
    expect(fields[types[:contractor].public_id]).to include("company_badge")
    expect(fields[types[:visitor].public_id]).to eq(with_tenant(acme) { types[:visitor].form_fields.reject(&:hidden?).map(&:key) })
  end

  it "n'enregistre pas une réponse à un champ masqué, d'un autre type ou inconnu" do
    map_groups!(acme)
    visitor_type = with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      type.form_fields.create!(key: "internal_note", kind: "text", requirement: "hidden", label_i18n: { "fr" => "Note interne" })
      type
    end
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Marie", last_name: "Curie", internal_note: "x", company_badge: "y", pirate: "z" } }
    expect(response).to have_http_status(:created)
    answers = with_tenant(acme) { CheckIn.sole.answers }
    expect(answers.keys).not_to include("internal_note", "company_badge", "pirate")
  end
end
