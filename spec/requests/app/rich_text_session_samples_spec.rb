# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-15 (E3 données insérables), règle 7 (aucun nom d'une autre entité chez un client). Geste final
# du 08/12 04h33 : dans une instance d'essai, le menu « Données » du règlement montrait « Acme SA »
# (exemple fixe du schéma) ; « Siège de Lausanne » de même pour la donnée « site ». Les exemples « entité » et « site » sont
# ceux de l'entité de la SESSION et de son site par défaut, à l'écran (contexte du back-office) comme dans l'aperçu serveur.
RSpec.describe "Éditeur riche : exemples des données pris dans l'entité de la session", :roles do
  let(:globex) { create(:tenant, :globex) }
  let(:fictitious) { RichText::Schema.variables.values_at("tenant.name", "site.name").map { |v| v.fetch("sample") } }
  let(:doc) do
    { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "variable", "attrs" => { "key" => "tenant.name" } }, { "type" => "text", "text" => " — " },
      { "type" => "variable", "attrs" => { "key" => "site.name" } }
    ] } ] }
  end

  before do
    create(:site, name: "Entrepôt de Globex", tenants: [ globex ])
    map_groups!(globex)
    sign_in("f.dubois", slug: "globex")
  end

  it "le contexte du back-office donne l'entité et son site par défaut, aucun exemple fixe d'une autre entité" do
    get "/app"
    context = JSON.parse(Nokogiri::HTML(response.body).at_css("#app")["data-context"])
    expect(context.dig("tenant", "name")).to eq(globex.name)
    expect(context["default_site_name"]).to eq("Entrepôt de Globex")
    expect(response.body).not_to include(*fictitious)
  end

  it "l'aperçu du serveur remplace « entité » et « site » par ceux de la session (page, e-mail, texte)" do
    post "/app/admin/rich_text/preview", params: { profile: "long", context: "privacy", doc: doc }, as: :json
    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect([ body["html"], body["email"], body["text"] ]).to all(include(globex.name, "Entrepôt de Globex"))
    expect(body.values_at("html", "email", "text").join).not_to include(*fictitious)
  end
end
