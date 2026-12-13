# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (reste, ordre d'Axionyx du 08/12 03h11 : les consignes de sécurité passent dans
# l'éditeur riche), KIO-12, V2-18 (en vigueur = version publiée). Saisie riche à la fiche du type → publication → l'écran
# « safety » de la tablette montre la MÊME mise en forme (HTML de notre rendu serveur) ; le texte brut reste servi aux
# tablettes pas encore rechargées ; un texte d'avant s'affiche à l'identique sans être réécrit.
RSpec.describe "Consignes de sécurité en contenu riche (V2 point 15)", :roles do
  let(:acme) { create(:tenant, :acme, locales: %w[fr de]) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:visitor_type) do
    with_tenant(acme) do
      VisitorType.install_defaults!.find { |t| t.key == "delivery" }.tap do |type|
        type.update!(flow: %w[identity host safety summary], safety_text_i18n: { "fr" => "Gilet jaune sur le quai." })
        JourneyVersion.sync_legacy_draft!(type) # le parcours publié suit le brouillon d'E6, pas la colonne flow
      end
    end
  end
  let(:rich_doc) do
    { "type" => "doc", "content" => [
      { "type" => "heading", "attrs" => { "level" => 2 }, "content" => [ { "type" => "text", "text" => "Quai de livraison" } ] },
      { "type" => "paragraph", "content" => [
        { "type" => "text", "text" => "Gilet jaune", "marks" => [ { "type" => "bold" } ] },
        { "type" => "text", "text" => " obligatoire sur le site " },
        { "type" => "variable", "attrs" => { "key" => "site.name" } }
      ] }
    ] }
  end

  def safety_payload
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    post "/kiosk/safety", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                    answers: { first_name: "Léo", last_name: "Livreur", email: "leo@transports.example" } }
    response.parsed_body
  end

  it "enregistre le document à la fiche du type, et l'écran « safety » le montre mis en forme après « Publier »", :aggregate_failures do
    visitor_type && site
    map_groups!(acme)
    sign_in("b.keller")
    patch "/app/admin/visitor_types/#{visitor_type.public_id}", params: { visitor_type: { safety_doc: { "fr" => rich_doc } } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("visitor_type", "safety_doc", "fr")).to eq(rich_doc)
    expect(visitor_type.reload.safety_text_i18n).to eq("fr" => "Quai de livraison\n\nGilet jaune obligatoire sur le site")
    # Journal : le champ affiché (consignes), jamais le nom technique du document.
    expect(with_tenant(acme) { AuditEvent.where(action: "visitor_type.updated").last.after_data["fields"] }).to eq([ "safety_text_i18n" ])
    reset!
    expect(safety_payload["text"]).to eq("Gilet jaune sur le quai.") # gel paresseux : l'ancien texte reste servi

    KioskPublication.publish!(site_tenant, author: nil)
    reset!
    payload = safety_payload
    html = Nokogiri::HTML5.fragment(payload["html"])
    expect(html.at_css("h3").text).to eq("Quai de livraison") # titre de niveau 2 : h3 sous le h1 de l'écran
    expect(html.css("strong").map(&:text)).to eq([ "Gilet jaune" ])
    expect(html.at_css("p").text).to eq("Gilet jaune obligatoire sur le site Siège")
    expect(payload["text"]).to eq("Quai de livraison\n\nGilet jaune obligatoire sur le site Siège")
  end

  it "texte d'avant (jamais réenregistré) : servi à l'identique, en HTML échappé, rien de réécrit" do
    with_tenant(acme) { visitor_type.update!(safety_text_i18n: { "fr" => "Pas de <b>balise</b> & pas de *gras*." }) }
    KioskPublication.publish!(site_tenant, author: nil)
    payload = safety_payload
    expect(payload["text"]).to eq("Pas de <b>balise</b> & pas de *gras*.")
    expect(payload["html"]).to eq(%(<div class="rt"><p>Pas de &lt;b&gt;balise&lt;/b&gt; &amp; pas de *gras*.</p></div>))
    expect(visitor_type.reload.safety_doc_i18n).to be_nil
  end

  it "refuse un document hors schéma : 422, rien d'écrit" do
    visitor_type
    map_groups!(acme)
    sign_in("b.keller")
    bad = { "type" => "doc", "content" => [ { "type" => "script", "content" => [] } ] }
    patch "/app/admin/visitor_types/#{visitor_type.public_id}", params: { visitor_type: { safety_doc: { "fr" => bad } } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(visitor_type.reload.safety_doc_i18n).to be_nil
    expect(visitor_type.safety_text_i18n).to eq("fr" => "Gilet jaune sur le quai.")
  end
end
