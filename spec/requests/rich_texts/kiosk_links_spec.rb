# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15, décision d'Axionyx du 08/12 04h34 (la tablette ne quitte jamais l'application),
# RGPD-03, KIO-06, KIO-12. Tout HTML riche servi au kiosque (confidentialité, consignes de sécurité, textes du site,
# arrivée) est sans <a>, texte et adresse présents ; la page publique de confidentialité garde son lien cliquable.
RSpec.describe "Liens dans le HTML riche servi au kiosque (V2 point 15)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:linked) do
    { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "Voir " },
      { "type" => "text", "text" => "notre site", "marks" => [ { "type" => "link", "attrs" => { "href" => "https://acme.example/info" } } ] }
    ] } ] }
  end
  let!(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "delivery" } } }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      acme.assign_privacy_documents({ "fr" => linked }).save!
      visitor_type.assign_safety_documents({ "fr" => linked }).save!
    end
    site_tenant.update_settings!(site_tenant.site_settings.merge({}).rich_text_changes(
      # L'accueil est vérifié plus bas, sur le brouillon (site_text_html, release: nil) ; une adresse web ne bloque plus sa
      # publication (décision liens du 08/12 05h34, confirmée 07h18).
      %w[farewell waiting_area instructions badge_instructions].index_with { { "fr" => linked } }
    ))
    KioskPublication.publish!(site_tenant, author: nil)
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
  end

  def no_link!(html, label)
    fragment = Nokogiri::HTML5.fragment(html.to_s)
    expect(fragment.css("a")).to be_empty, "#{label} : <a> servi au kiosque"
    expect(fragment.text).to include("Voir notre site (acme.example/info)"), label
  end

  it "état de la tablette, consignes de sécurité et réponse d'arrivée : aucun <a>, texte et adresse présents", :aggregate_failures do
    get "/kiosk/state", headers: { "Accept" => "application/json" }
    tenant = response.parsed_body["tenants"].sole
    no_link!(tenant.dig("privacy_html", "fr"), "confidentialité")
    no_link!(tenant.dig("theme", "texts_html", "farewell", "fr"), "au revoir")
    no_link!(tenant.dig("site_texts_html", "waiting_area", "fr"), "lieu d'attente")
    no_link!(tenant.dig("site_texts_html", "badge_instructions", "fr"), "consigne de badge")
    expect(response.body).not_to include("<a ")

    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Léo", last_name: "Livreur", email: "leo@transports.example" } }
    expect(response).to have_http_status(:created), response.body
    body = response.parsed_body
    %w[instructions_html waiting_area_html farewell_html].each { |key| no_link!(body[key], key) }
    expect(response.body).not_to include("<a ")
  end

  it "écran des consignes de sécurité : aucun <a>" do
    briefing = with_tenant(acme) { SafetyBriefing.present(visitor_type, video_url: nil, site_tenant: site_tenant) }
    expect(Nokogiri::HTML5.fragment(briefing[:html].to_s).css("a")).to be_empty
    expect(Nokogiri::HTML5.fragment(briefing[:html].to_s).text).to include("Voir notre site (acme.example/info)")
  end

  it "accueil (titre de la tablette, refusé à la publication s'il contient une adresse web) : rendu sans <a> quand même" do
    site_tenant.update_settings!(site_tenant.site_settings.rich_text_changes({ "welcome" => { "fr" => linked } }))
    html = TextsPart.site_text_html(site_tenant.reload, "welcome", "fr", release: nil)
    expect(Nokogiri::HTML5.fragment(html).css("a")).to be_empty
    expect(Nokogiri::HTML5.fragment(html).text).to include("Voir notre site (acme.example/info)")
  end

  it "page publique de confidentialité (hors tablette) : le lien reste cliquable" do
    get "/visit/privacy/#{acme.public_id}", params: { locale: "fr" }
    expect(Nokogiri::HTML5(response.body).at_css("[data-testid=privacy-text] a")["href"]).to eq("https://acme.example/info")
  end
end
