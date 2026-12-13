# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (reste, ordre d'Axionyx du 08/12 03h11 : la consigne de badge passe dans l'éditeur
# riche), KIO-09, V2-18. Enregistrée en document au PATCH du site (settings.texts_doc), servie à
# l'arrivée en HTML de notre rendu serveur (badge_instructions_html) et en texte (badge_instructions), données remplacées :
# l'hôte toujours, le nom du visiteur jamais pour un visiteur sans rendez-vous (aucun écho de sa saisie, KIO-09).
RSpec.describe "Consigne de badge en contenu riche (V2 point 15)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:visitor_type) do
    with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "delivery" }.tap { |t| t.update!(print_label: true) } }
  end
  let(:badge_doc) do
    { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "Bonjour " },
      { "type" => "variable", "attrs" => { "key" => "visitor.first_name" } },
      { "type" => "text", "text" => ", " },
      { "type" => "text", "text" => "badge visible", "marks" => [ { "type" => "bold" } ] },
      { "type" => "text", "text" => " à " },
      { "type" => "variable", "attrs" => { "key" => "site.name" } },
      { "type" => "text", "text" => " ; " },
      { "type" => "variable", "attrs" => { "key" => "host.name" } },
      { "type" => "text", "text" => " vous attend." }
    ] } ] }
  end

  before { map_groups!(acme) } # annuaire factice : hôtes (David Favre) et administrateur

  def arrive
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Léo", last_name: "Livreur", email: "leo@transports.example" } }
    expect(response).to have_http_status(:created), response.body
    response.parsed_body
  end

  it "enregistre le document au PATCH du site, garde le texte brut, et l'arrivée le sert mis en forme après « Publier »", :aggregate_failures do
    visitor_type
    sign_in("b.keller")
    patch "/app/admin/sites/#{site.public_id}", params: { settings: { texts_doc: { badge_instructions: { fr: badge_doc } } } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("site", "settings", "texts_doc", "badge_instructions", "fr")).to eq(badge_doc)
    settings = site_tenant.reload.site_settings.to_h
    expect(settings["texts_doc"]).to eq("badge_instructions" => { "fr" => badge_doc })
    expect(settings.dig("texts", "badge_instructions", "fr")).to eq("Bonjour, badge visible à Siège ; vous attend.") # pi15-m2 : ni trou ni double espace
    expect(with_tenant(acme) { AuditEvent.where(action: "site_tenant.updated").last.after_data["fields"] }).to eq([ "texts" ])

    KioskPublication.publish!(site_tenant, author: nil)
    reset!
    body = arrive
    html = Nokogiri::HTML5.fragment(body["badge_instructions_html"])
    expect(html.css("strong").map(&:text)).to eq([ "badge visible" ])
    expect(html.at_css("p").text).to eq("Bonjour, badge visible à Siège ; David Favre vous attend.") # KIO-09 : jamais « Léo »
    expect(body["badge_instructions"]).to eq(html.at_css("p").text) # texte = HTML, hôte compris (pi15-m2)
    expect(body.to_json).not_to include("Léo")
  end

  it "texte d'avant : servi à l'identique (texte et HTML échappé), rien de réécrit" do
    site_tenant.update_settings!(texts: { "badge_instructions" => { "fr" => "Badge <visible> & *rendu*." } })
    visitor_type # avant la publication : un type né après n'est pas proposé (V2-18)
    KioskPublication.publish!(site_tenant, author: nil)
    body = arrive
    expect(body["badge_instructions"]).to eq("Badge <visible> & *rendu*.")
    expect(body["badge_instructions_html"]).to eq(%(<div class="rt"><p>Badge &lt;visible&gt; &amp; *rendu*.</p></div>))
    expect(site_tenant.reload.site_settings.to_h["texts_doc"]).to eq({})
  end

  it "refuse un document hors schéma (bloc non permis au profil court) : 422, rien d'écrit" do
    sign_in("b.keller")
    table = { "type" => "doc", "content" => [ { "type" => "horizontalRule" } ] }
    patch "/app/admin/sites/#{site.public_id}", params: { settings: { texts_doc: { badge_instructions: { fr: table } } } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(site_tenant.reload.site_settings.to_h["texts_doc"]).to eq({})
  end

  # Revue de code pi15-m1 : un envoi trop gros est refusé AVANT toute analyse (taille bornée), en clair, sans rien écrire ;
  # même garde pour la confidentialité (RichTextParams).
  it "refuse un envoi trop gros (consigne du site, confidentialité) : 422 « trop long », rien d'écrit", :aggregate_failures do
    sign_in("b.keller")
    words = Array.new(40_000) { { "type" => "text", "text" => "x" } }
    huge = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => words } ] }
    patch "/app/admin/sites/#{site.public_id}", params: { settings: { texts_doc: { badge_instructions: { fr: huge } } } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["error"]).to eq("invalid")
    expect(site_tenant.reload.site_settings.to_h["texts_doc"]).to eq({})
    patch "/app/admin/tenant", params: { tenant: { privacy_doc: { fr: huge } } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(acme.reload.privacy_doc).to be_nil
  end
end
