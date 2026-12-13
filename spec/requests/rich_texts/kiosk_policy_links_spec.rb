# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (revue lk-M1 de la revue de code et d'Axionyx du 08/12, décision d'Axionyx du 08/12 04h34 : la
# tablette ne quitte jamais l'application), KIO-05, VIS-05, ADM-13. Un règlement dont le corps contient un lien : aucun
# <a> servi à la tablette (texte et adresse présents), le lien gardé sur le lien visiteur, l'aperçu du back-office et le
# PDF ; l'empreinte signée au kiosque reste celle de l'arbre du document (inchangée par le rendu).
RSpec.describe "Règlement avec lien : tablette sans <a>, lien gardé ailleurs (lk-M1)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:linked) do
    { "fr" => { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "Voir " },
      { "type" => "text", "text" => "notre charte", "marks" => [ { "type" => "link", "attrs" => { "href" => "https://acme.example/charte" } } ] }
    ] } ] } }
  end
  let!(:safety) do
    with_tenant(acme) do
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité" }, body_i18n: { "fr" => "Voir notre charte" },
                      body_format: "rt1", body_doc_i18n: linked)
    end
  end
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }

  before { map_groups!(acme) }

  it "tablette : aucun <a>, « notre charte (acme.example/charte) » ; signature au kiosque d'empreinte inchangée", :aggregate_failures do
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    post "/kiosk/policies", params: { tenant: acme.public_id, answers: { first_name: "Léa", last_name: "Lien", email: "lea@lien.example" } }
    expect(response).to have_http_status(:ok), response.body
    shown = response.parsed_body["policies"].sole
    fragment = Nokogiri::HTML5.fragment(shown["html"])
    expect(fragment.css("a")).to be_empty
    expect(fragment.text).to include("Voir notre charte (acme.example/charte)")
    expect(response.body).not_to include("<a ")
    expected = with_tenant(acme) { safety.content_sha256("fr") }
    expect(expected).to eq(Digest::SHA256.hexdigest(JSON.generate([ "safety", 1, "Sécurité", linked["fr"], safety.validity_days, "rt1" ])))
  end

  it "lien visiteur (/visit/:token) : le lien reste cliquable" do
    invited = with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: 2.days.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Ann", last_name: "Lee", email: "ann@lee.example"))
    end
    token = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: invited.visitor, purpose: "sign") }.last
    get "/visit/#{token}"
    shown = JSON.parse(Nokogiri::HTML5(response.body).at_css("#visit")["data-context"])["policies"].sole
    expect(Nokogiri::HTML5.fragment(shown["html"]).at_css("a")["href"]).to eq("https://acme.example/charte")
  end

  it "back-office (aperçu de la fiche) et PDF : le lien reste un lien", :aggregate_failures do
    sign_in("b.keller")
    get "/app/admin/policies/#{safety.public_id}", headers: { "Accept" => "application/json" }
    expect(Nokogiri::HTML5.fragment(response.parsed_body.dig("policy", "preview", "fr")).at_css("a")["href"]).to eq("https://acme.example/charte")

    get "/app/admin/policies/#{safety.public_id}/pdf", params: { lang: "fr" }
    expect(response.media_type).to eq("application/pdf")
    reader = PDF::Reader.new(StringIO.new(response.body))
    uris = reader.objects.values.filter_map { |o| o.is_a?(Hash) && o[:A].is_a?(Hash) ? reader.objects.deref(o[:A])[:URI] : nil }
    uris += reader.objects.values.filter_map { |o| o.is_a?(Hash) ? o[:URI] : nil }
    expect(uris).to include("https://acme.example/charte")
    expect(reader.pages.map(&:text).join(" ")).to include("notre charte")
  end
end
