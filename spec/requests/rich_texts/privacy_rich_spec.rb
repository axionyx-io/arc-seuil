# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (reste, ordre d'Axionyx du 08/12 03h11 : la confidentialité passe dans l'éditeur riche),
# RGPD-03, V2-18 (en vigueur = version publiée). Saisie riche à l'écran « Entité » → publication → la tablette, la page
# publique et l'e-mail d'invitation montrent la MÊME mise en forme (même SeuilDoc, rendus serveur) ; le texte brut reste
# servi aux tablettes pas encore rechargées ; un texte d'avant s'affiche à l'identique sans être réécrit.
RSpec.describe "Confidentialité en contenu riche (V2 point 15)" do
  let(:acme) { create(:tenant, :acme, locales: %w[fr de], privacy_text: { "fr" => "Ancien texte." }) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:bold_doc) do
    { "type" => "doc", "content" => [
      { "type" => "paragraph", "content" => [
        { "type" => "text", "text" => "Données", "marks" => [ { "type" => "bold" } ] },
        { "type" => "text", "text" => " gardées 12 mois chez " },
        { "type" => "variable", "attrs" => { "key" => "tenant.name" } }
      ] },
      { "type" => "bulletList", "content" => [
        { "type" => "listItem", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Contact : dpo@acme.example" } ] } ] }
      ] }
    ] }
  end

  def save_privacy(docs)
    map_groups!(acme)
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { privacy_doc: docs } }, as: :json
  end

  def kiosk_tenant
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    get "/kiosk/state", headers: { "Accept" => "application/json" }
    response.parsed_body["tenants"].sole
  end

  it "enregistre le document, garde le texte brut à jour, et n'atteint la tablette qu'à « Publier »", :aggregate_failures do
    site
    save_privacy({ "fr" => bold_doc })
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("tenant", "privacy_doc", "fr")).to eq(bold_doc)
    acme.reload
    expect(acme.privacy_doc).to eq("fr" => bold_doc)
    expect(acme.privacy_text).to eq("fr" => "Données gardées 12 mois chez Acme SA\n\n– Contact : dpo@acme.example")
    # Gel paresseux : la version n°1 fige la confidentialité SERVIE (l'ancienne) ; la tablette ne change qu'à la publication.
    reset!
    expect(kiosk_tenant["privacy"]).to eq("fr" => "Ancien texte.", "de" => "Ancien texte.")

    KioskPublication.publish!(site_tenant, author: nil)
    reset!
    tenant = kiosk_tenant
    html = Nokogiri::HTML5.fragment(tenant["privacy_html"]["fr"])
    expect(html.css("strong").map(&:text)).to eq([ "Données" ])
    expect(html.at_css("p").text).to eq("Données gardées 12 mois chez Acme SA") # donnée remplacée au rendu (span.rt-var)
    expect(html.css("li").map(&:text)).to eq([ "Contact : dpo@acme.example" ])
    expect(tenant["privacy_html"]["de"]).to eq(tenant["privacy_html"]["fr"]) # repli sur la langue par défaut
    expect(tenant["privacy"]["fr"]).to eq("Données gardées 12 mois chez Acme SA\n\n– Contact : dpo@acme.example")
  end

  it "page publique : même HTML assaini que la tablette, données remplacées" do
    with_tenant(acme) { acme.assign_privacy_documents({ "fr" => bold_doc }).save! }
    KioskPublication.publish!(site_tenant, author: nil)
    get "/visit/privacy/#{acme.public_id}", params: { locale: "fr" }
    page = Nokogiri::HTML5(response.body).at_css("[data-testid=privacy-text]")
    expect(page.css("strong").map(&:text)).to eq([ "Données" ])
    expect(page.at_css("p").text).to eq("Données gardées 12 mois chez Acme SA")
    expect(page.css("li").map(&:text)).to eq([ "Contact : dpo@acme.example" ])
  end

  it "invitation d'une installation interne : HTML d'e-mail mis en forme, partie texte en clair" do
    acme.update!(internal_install: true)
    with_tenant(acme) { acme.assign_privacy_documents({ "fr" => bold_doc }).save! }
    KioskPublication.publish!(site_tenant, author: nil)
    participation = with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      create(:visit_visitor, visit: create(:visit, site: site, visitor_type: type, scheduled_at: 3.days.from_now), visitor: create(:visitor, email: "m@x.example"))
    end
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: participation).invitation.message }
    block = Nokogiri::HTML5(mail.html_part.decoded).at_css("[data-block=privacy]")
    expect(block.css("strong").map(&:text)).to include("Données")
    expect(block.text).to include("gardées 12 mois chez Acme SA", "Contact : dpo@acme.example")
    expect(mail.text_part.decoded).to include("Données gardées 12 mois chez Acme SA", "– Contact : dpo@acme.example")
    expect(mail.text_part.decoded).not_to include("<strong>", "**")
  end

  it "texte d'avant (jamais réenregistré) : servi à l'identique, proposé à l'éditeur converti, rien de réécrit" do
    KioskPublication.publish!(site_tenant, author: nil)
    tenant = kiosk_tenant
    expect(tenant["privacy"]["fr"]).to eq("Ancien texte.")
    expect(tenant["privacy_html"]["fr"]).to eq(%(<div class="rt"><p>Ancien texte.</p></div>))
    reset!
    map_groups!(acme)
    sign_in("b.keller")
    get "/app/admin/tenant", as: :json
    expect(response.parsed_body.dig("tenant", "privacy_doc", "fr", "content", 0, "content", 0, "text")).to eq("Ancien texte.")
    expect(acme.reload.privacy_doc).to be_nil
  end

  it "refuse un document hors schéma (balise, lien javascript) : 422 en clair, rien d'écrit" do
    site
    bad = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "clic", "marks" => [ { "type" => "link", "attrs" => { "href" => "javascript:alert(1)" } } ] }
    ] } ] }
    save_privacy({ "fr" => bad })
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"]).to be_present
    expect(acme.reload.privacy_doc).to be_nil
    expect(acme.privacy_text).to eq("fr" => "Ancien texte.")
  end
end
