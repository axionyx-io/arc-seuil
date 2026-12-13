# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (reste, Axionyx 08/12 03h11 : accueil, au revoir, consignes, lieu d'attente et lieu
# d'attente par entrée dans l'éditeur riche), ADM-06, ADM-16, KIO-06, KIO-09, V2-18, NOT-05 (avis de colis). Saisis en
# document au PATCH du site, servis après « Publier » en texte brut ET en HTML de notre rendu serveur (assaini) : état de
# la tablette (theme.texts_html, site_texts_html), réponse d'arrivée (*_html, hôte remplacé, prénom jamais renvoyé à un
# visiteur sans rendez-vous), avis de colis (rendu d'e-mail). Un texte d'avant reste servi à l'identique.
RSpec.describe "Textes du site en contenu riche (V2 point 15)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let!(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "delivery" } } }
  let(:docs) do
    { "welcome" => { "fr" => run("Bienvenue ", bold: "au siège") },
      "farewell" => { "fr" => run("Merci ", var: "visitor.first_name", after: ", bonne visite !") },
      "instructions" => { "fr" => run("Présentez-vous, ", var: "host.name", after: " vient vous chercher.") },
      "waiting_area" => { "fr" => run("Salon ", bold: "B") } }
  end

  def run(text, bold: nil, var: nil, after: "")
    nodes = [ { "type" => "text", "text" => text } ]
    nodes << { "type" => "text", "text" => bold, "marks" => [ { "type" => "bold" } ] } if bold
    nodes << { "type" => "variable", "attrs" => { "key" => var } } if var
    nodes << { "type" => "text", "text" => after } if after.present?
    { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => nodes } ] }
  end


  before { map_groups!(acme) } # annuaire factice : hôtes (David Favre) et administrateur

  def save!(settings: { texts_doc: docs }, site_attrs: nil)
    sign_in("b.keller")
    patch "/app/admin/sites/#{site.public_id}", params: { settings: settings, site: site_attrs }.compact, as: :json
    expect(response).to have_http_status(:ok), response.body
    reset!
  end

  def kiosk_state
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
    get "/kiosk/state", headers: { "Accept" => "application/json" }
    response.parsed_body["tenants"].sole
  end

  def arrive
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Léo", last_name: "Livreur", email: "leo@transports.example" } }
    expect(response).to have_http_status(:created), response.body
    response.parsed_body
  end

  def fragment(html) = Nokogiri::HTML5.fragment(html)

  it "accueil, au revoir, consignes, lieu d'attente : texte brut et HTML à la tablette après « Publier », données remplacées", :aggregate_failures do
    save!
    expect(site_tenant.reload.site_settings.to_h["texts_doc"]).to eq(docs)
    expect(site_tenant.site_settings.to_h.dig("texts", "instructions", "fr")).to eq("Présentez-vous, vient vous chercher.")
    KioskPublication.publish!(site_tenant, author: nil)

    tenant = kiosk_state
    expect(fragment(tenant.dig("theme", "texts_html", "welcome", "fr")).css("strong").map(&:text)).to eq([ "au siège" ])
    expect(tenant.dig("theme", "texts", "welcome", "fr")).to eq("Bienvenue au siège")
    expect(tenant.dig("theme", "texts", "farewell", "fr")).to eq("Merci, bonne visite !") # pi15-m2 : ni trou ni double espace
    expect(fragment(tenant.dig("site_texts_html", "waiting_area", "fr")).css("strong").map(&:text)).to eq([ "B" ])
    expect(tenant.dig("site_texts", "instructions", "fr")).to eq("Présentez-vous, vient vous chercher.")

    body = arrive
    expect(body["instructions"]).to eq("Présentez-vous, David Favre vient vous chercher.")
    expect(fragment(body["instructions_html"]).text).to eq("Présentez-vous, David Favre vient vous chercher.")
    expect(body["waiting_area"]).to eq("Salon B")
    expect(fragment(body["waiting_area_html"]).css("strong").map(&:text)).to eq([ "B" ])
    expect(body["farewell"]).to eq("Merci, bonne visite !") # KIO-09 : jamais « Léo » pour un visiteur sans rendez-vous
    expect(fragment(body["farewell_html"]).text).to eq("Merci, bonne visite !")
    expect(body.to_json).not_to include("Léo")
  end

  # Geste tôt de relecture2 du 08/12 05h55 : document RÉEL du navigateur, espaces INSÉCABLES (U+00A0) autour du prénom
  # (« Bonne route\u00A0 », donnée, « \u00A0 », « MERCI » en gras) ; la tablette montrait « Bonne route  MERCI ».
  it "au revoir saisi au navigateur (espaces insécables autour du prénom) : un seul espace à la tablette, en HTML comme en texte", :aggregate_failures do
    nbsp = "\u00A0"
    browser = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "Bonne route#{nbsp}" }, { "type" => "variable", "attrs" => { "key" => "visitor.first_name" } },
      { "type" => "text", "text" => nbsp }, { "type" => "text", "text" => "MERCI", "marks" => [ { "type" => "bold" } ] }
    ] } ] }
    save!(settings: { texts_doc: docs.merge("farewell" => { "fr" => browser }) })
    KioskPublication.publish!(site_tenant, author: nil)
    kiosk_state
    body = arrive
    shown = fragment(body["farewell_html"]).text
    expect(shown.gsub(nbsp, " ")).to eq("Bonne route MERCI"), shown.inspect
    expect(body["farewell"].gsub(nbsp, " ")).to eq("Bonne route MERCI")
    expect(fragment(body["farewell_html"]).at_css("strong").text).to eq("MERCI")
  end

  it "lieu d'attente d'une entrée : document enregistré, préféré à celui du site à l'arrivée par cette entrée" do
    entrance_doc = run("Guérite ", bold: "du quai")
    entrances = [ Site::DEFAULT_ENTRANCE.merge("waiting_area_doc_i18n" => { "fr" => entrance_doc }) ]
    save!(site_attrs: { entrances: entrances })
    expect(site.reload.entrance_list.first).to include("waiting_area_doc_i18n" => { "fr" => entrance_doc }, "waiting_area_i18n" => { "fr" => "Guérite du quai" })
    KioskPublication.publish!(site_tenant, author: nil)
    kiosk_state
    body = arrive
    expect(body["waiting_area"]).to eq("Guérite du quai")
    expect(fragment(body["waiting_area_html"]).css("strong").map(&:text)).to eq([ "du quai" ])
  end

  it "avis de colis : lieu d'attente mis en forme par le rendu d'e-mail dans la phrase, texte en clair à côté" do
    save!
    KioskPublication.publish!(site_tenant, author: nil)
    recipient = create(:user, name: "David Favre", email: "d.favre@acme.example")
    parcel = with_tenant(acme) { create(:parcel, site: site, recipient_user: recipient, carrier: "DHL", reference: "JD0146", received_at: Time.current) }
    mail = with_tenant(acme) { ParcelMailer.with(parcel: parcel).parcel_received.message }
    expect(Nokogiri::HTML5(mail.html_part.decoded).css("p").find { |p| p.text.include?("Salon") }.css("strong").map(&:text)).to eq([ "B" ])
    expect(mail.text_part.decoded).to include("Salon B")
    expect(mail.text_part.decoded).not_to include("<strong>")
  end

  it "textes d'avant (jamais réenregistrés) : servis à l'identique, HTML échappé, rien de réécrit", :aggregate_failures do
    site_tenant.update_settings!(texts: { "welcome" => { "fr" => "Bienvenue <chez> *nous*" }, "instructions" => { "fr" => "Ligne 1\nLigne 2" } })
    KioskPublication.publish!(site_tenant, author: nil)
    tenant = kiosk_state
    expect(tenant.dig("theme", "texts", "welcome", "fr")).to eq("Bienvenue <chez> *nous*")
    expect(tenant.dig("theme", "texts_html", "welcome", "fr")).to eq(%(<div class="rt"><p>Bienvenue &lt;chez&gt; *nous*</p></div>))
    expect(tenant.dig("site_texts", "instructions", "fr")).to eq("Ligne 1\nLigne 2")
    expect(site_tenant.reload.site_settings.to_h["texts_doc"]).to eq({})
  end

  it "refuse un lieu d'attente d'entrée hors schéma : 422, rien d'écrit" do
    sign_in("b.keller")
    bad = { "type" => "doc", "content" => [ { "type" => "bulletList", "content" => [] } ] }
    entrances = [ Site::DEFAULT_ENTRANCE.merge("waiting_area_doc_i18n" => { "fr" => bad }) ]
    patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: entrances } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(site.reload.entrance_list.first).not_to have_key("waiting_area_doc_i18n")
  end

  # G5 de l'assemblage (LOW, Axionyx 08h28) : documents d'une entrée envoyés comme une CHAÎNE (ou une liste) : 422
  # rich_text comme les textes du site (texts_doc_param), jamais une erreur 500 ; rien d'écrit.
  [ "pas un document", [ "fr" ] ].each do |raw|
    it "refuse des documents de lieu d'attente qui ne sont pas un objet (#{raw.class}) : 422, rien d'écrit" do
      sign_in("b.keller")
      before = site.reload.entrance_list
      entrances = [ Site::DEFAULT_ENTRANCE.merge("waiting_area_doc_i18n" => raw) ]
      patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: entrances } }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["details"]).to eq([ "Le contenu reçu n'est pas un texte valide." ])
      expect(site.reload.entrance_list).to eq(before)
    end
  end

  # Geste du 08/12 08h40 (PDF importé deux fois dans l'accueil), tranché par Axionyx à 08h43 : le refus nomme le champ, la
  # langue et la limite (« Accueil (FR) : texte trop long (3 716 caractères, 2 000 au plus) »), jamais « Le texte est trop
  # long. » seul ; l'écran l'affiche à côté du champ (spec/system/admin/site_rich_text_field_error_spec.rb).
  it "texte trop long : 422 qui nomme le champ, la langue, la longueur et la limite ; rien d'écrit", :aggregate_failures do
    sign_in("b.keller")
    long = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "a" * 2100 } ] } ] }
    patch "/app/admin/sites/#{site.public_id}", params: { settings: { texts_doc: { "welcome" => { "fr" => run("Bonjour"), "de" => long } } } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to eq([ { "field" => "welcome", "locale" => "de", "code" => "too_long", "count" => 2100, "max" => 2000 } ])
    expect(response.parsed_body["details"].join.tr("\u00A0\u202F", "  ")).to include("DE : texte trop long (2 100 caractères, 2 000 au plus).")
    expect(site_tenant.reload.site_settings.to_h["texts_doc"].to_h).not_to have_key("welcome")
  end
end
