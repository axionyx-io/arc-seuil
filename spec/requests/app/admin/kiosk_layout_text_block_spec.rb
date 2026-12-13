# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (bloc « Texte » de l'accueil en gabarit), V2 point 15 (contenu riche, partage décidé par
# Axionyx le 08/12 06h47 : part serveur Axionyx ; décision 04h34, la tablette ne quitte jamais l'application),
# KIO-01. Le bloc « Texte » porte un document par langue (profil « layout ») ; à l'enregistrement son texte brut en est
# réécrit (données de l'entité et du site) ; l'éditeur relit un bloc d'avant converti ; la part apparence publiée sert à
# la tablette le HTML de kiosk_html (aucun <a>, adresse entre parenthèses), clé « html » absente sans document ; une
# adresse web dans le titre ou le texte ne bloque plus la publication.
RSpec.describe "Bloc « Texte » riche de l'accueil en gabarit (V2-17, V2 point 15)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:rich) do
    { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "Bienvenue chez " }, { "type" => "variable", "attrs" => { "key" => "tenant.name" } },
      { "type" => "text", "text" => " : " },
      { "type" => "text", "text" => "plan du site", "marks" => [ { "type" => "bold" }, { "type" => "link", "attrs" => { "href" => "https://acme.example/plan" } } ] }
    ] } ] }
  end

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    sign_in("b.keller")
  end

  def draft = (get("/app/admin/kiosk_layout", params: { site: site.public_id }) && response.parsed_body)

  def save(document, lock_version)
    patch "/app/admin/kiosk_layout", params: { site: site.public_id, document: document, lock_version: lock_version }.to_json,
                                     headers: { "CONTENT_TYPE" => "application/json" }
  end

  def with_text_block(document, block)
    document = document.deep_dup
    document["blocks"] << block
    document["orientations"].each_value { |layout| layout["zones"]["main"] << block["id"] }
    document
  end

  def tablet_appearance
    get "/kiosk/state"
    response.parsed_body["tenants"].sole["appearance"]
  end

  it "enregistre le document, réécrit le texte brut ; la tablette publiée reçoit le HTML sans <a>, adresse entre parenthèses", :aggregate_failures do
    first = draft
    save(with_text_block(first["document"], { "id" => "text", "kind" => "text", "props" => {}, "text" => { "fr" => "x" }, "doc" => { "fr" => rich } }), nil)
    expect(response).to have_http_status(:ok), response.body
    block = with_tenant(acme) { KioskLayout.sole.document["blocks"].find { |b| b["id"] == "text" } }
    expect(block["text"]).to eq("fr" => "Bienvenue chez Acme SA : plan du site (https://acme.example/plan)") # texte brut : TextRenderer
    expect(draft["text_docs"]).to eq("text" => { "fr" => rich })

    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    expect(response).to have_http_status(:created), response.body
    html = tablet_appearance.dig("html", "text", "fr")
    fragment = Nokogiri::HTML5.fragment(html)
    expect(fragment.css("a")).to be_empty
    expect(fragment.text).to eq("Bienvenue chez Acme SA : plan du site (acme.example/plan)")
    expect(fragment.at_css("strong").text).to eq("plan du site")
    expect(response.body).not_to include("<a ")
    # tx-m2 : la tablette ne reçoit jamais le document (marques de lien, adresses) : html et text seulement
    expect(response.body).not_to include("\"doc\"", "href")
    expect(tablet_appearance["layout"]["blocks"].find { |b| b["id"] == "text" }.keys).to contain_exactly("id", "kind", "props", "text")
  end

  # tx-m1 (tranché par Axionyx le 08/12 07h18) : 280 caractères TAPÉS, une donnée comptée comme sa balise ; le nom de
  # l'entité remplacé dans le texte brut ne compte pas.
  it "borne ce qui est tapé, pas le texte après remplacement du nom de l'entité" do
    acme.update!(name: "Acme SA, établissements réunis".ljust(120, "x")) # 120 : longueur maximale d'un nom d'entité
    filler = "x" * (280 - "{{tenant.name}}".length)
    fits = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "variable", "attrs" => { "key" => "tenant.name" } }, { "type" => "text", "text" => filler } ] } ] }
    save(with_text_block(draft["document"], { "id" => "text", "kind" => "text", "props" => {}, "text" => { "fr" => "x" }, "doc" => { "fr" => fits } }), nil)
    expect(response).to have_http_status(:ok), response.body
    expect(with_tenant(acme) { KioskLayout.sole.document["blocks"].find { |b| b["id"] == "text" }["text"]["fr"].length }).to be > 280
    over = fits.deep_dup.tap { |doc| doc["content"][0]["content"][1]["text"] += "y" }
    save(with_text_block(draft["document"].tap { |d| d["blocks"].reject! { |b| b["id"] == "text" }; d["orientations"].each_value { |l| l["zones"]["main"].delete("text") } },
                         { "id" => "text", "kind" => "text", "props" => {}, "text" => { "fr" => "x" }, "doc" => { "fr" => over } }), draft["lock_version"])
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("text_length:text:280")
  end

  it "bloc d'avant sans document : relu converti pour l'éditeur, rien de réécrit ; aucune clé « html », empreinte inchangée" do
    with_tenant(acme) do
      layout = KioskLayout.draft_for(site_tenant)
      layout.document = with_text_block(layout.document, { "id" => "text", "kind" => "text", "props" => {}, "text" => { "fr" => "Ligne *un*\nLigne deux" } })
      layout.save!
    end
    saved = with_tenant(acme) { KioskLayout.sole.document }
    preview = with_tenant(acme) { KioskParts::Appearance.preview(site_tenant) }
    expect(preview).not_to have_key("html")
    expect(draft["text_docs"]["text"]["fr"].to_json).to include("Ligne *un*")
    expect(with_tenant(acme) { KioskLayout.sole.document }).to eq(saved)
  end

  it "refuse un document hors profil (taille, alignement) ou posé sur un autre bloc que « Texte »" do
    first = draft
    sized = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "Grand", "marks" => [ { "type" => "textStyle", "attrs" => { "size" => "xl" } } ] } ] } ] }
    save(with_text_block(first["document"], { "id" => "text", "kind" => "text", "props" => {}, "text" => { "fr" => "x" }, "doc" => { "fr" => sized } }), nil)
    expect(response).to have_http_status(:unprocessable_content)
    titled = first["document"].deep_dup
    titled["blocks"].find { |b| b["kind"] == "title" }["doc"] = { "fr" => rich }
    save(titled, nil)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("doc:title")
  end

  it "une adresse web dans le titre ne bloque plus la publication (la tablette ne montre aucun lien)" do
    document = draft["document"].deep_dup
    document["blocks"].find { |b| b["kind"] == "title" }["text"] = { "fr" => "Voir www.acme.example" }
    save(document, nil)
    expect(response).to have_http_status(:ok), response.body
    expect(with_tenant(acme) { KioskPublication.problems(site_tenant) }).to eq({})
  end
end
