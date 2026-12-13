# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : REC-10 (modèles d'étiquette par type) : l'administrateur règle les champs et leur ordre, revient
# au standard, voit un aperçu PDF du modèle en cours (visiteur fictif), est prévenu qu'un logo SVG ne s'imprime pas ;
# réservé à l'administration de l'entité.
RSpec.describe "Administration : modèle d'étiquette (REC-10)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "contractor" } } }

  before do
    site # le site de l'aperçu (premier site de l'entité)
    map_groups!(acme)
  end

  def text(body) = PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join(" ").squish

  it "enregistre les champs et leur ordre, revient au standard, et refuse un champ inconnu" do
    sign_in("b.keller")
    patch "/app/admin/visitor_types/#{type.public_id}", params: { visitor_type: { label_fields: %w[name photo host] } }, as: :json
    expect(response.parsed_body["visitor_type"]).to include("label_fields" => %w[name photo host], "label_custom" => true)
    patch "/app/admin/visitor_types/#{type.public_id}", params: { visitor_type: { label_fields: %w[name telephone] } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    patch "/app/admin/visitor_types/#{type.public_id}", params: { visitor_type: { label_fields: [] } }, as: :json
    expect(response.parsed_body["visitor_type"]).to include("label_fields" => VisitorType::DEFAULT_LABEL_FIELDS, "label_custom" => false)
  end

  it "montre un aperçu PDF du modèle proposé, avec un visiteur fictif et un cadre pour la photo" do
    sign_in("b.keller")
    get "/app/admin/visitor_types/#{type.public_id}/label_preview.pdf", params: { fields: %w[visitor_type name photo] }
    expect([ response.status, response.media_type, response.headers["Cache-Control"] ]).to eq([ 200, "application/pdf", "no-store" ])
    content = text(response.body)
    expect(content.index("Intervenant")).to be < content.index("Marie Exemple")
    expect(content).to include("Photo")
    expect(content).not_to include("Exemple SA")
    get "/app/admin/visitor_types/#{type.public_id}/label_preview.pdf", params: { fields: %w[name inconnu] } # modèle du type
    expect(text(response.body)).to include("Exemple SA", "Marie Exemple")
  end

  it "signale les sites dont le logo SVG ne s'imprime pas sur l'étiquette" do
    sign_in("b.keller")
    site_tenant = site.site_tenant_for(acme)
    site_tenant.logo.attach(io: StringIO.new(%(<svg xmlns="http://www.w3.org/2000/svg"/>)), filename: "logo.svg", content_type: "image/svg+xml")
    get "/app/admin/visitor_types/#{type.public_id}"
    expect(response.parsed_body["visitor_type"]["label_logo_unprinted"]).to eq([ "Acme — siège" ])
    site_tenant.logo.attach(io: StringIO.new(QrImage.png("logo", size: 60)), filename: "logo.png", content_type: "image/png")
    get "/app/admin/visitor_types/#{type.public_id}"
    expect(response.parsed_body["visitor_type"]["label_logo_unprinted"]).to eq([])
  end

  # Revue 1a92c9c (LOW) : la date de l'aperçu est le jour du SITE, pas le jour UTC du serveur.
  it "date l'aperçu du jour du site, même quand le jour UTC est encore la veille" do
    site.update!(time_zone: "Pacific/Auckland") # UTC+13 en novembre
    travel_to(Time.utc(2026, 11, 14, 12, 0)) do # 15/11 01:00 à Auckland
      sign_in("b.keller")
      get "/app/admin/visitor_types/#{type.public_id}/label_preview.pdf", params: { site: site.public_id }
      expect(text(response.body)).to include(I18n.l(Date.new(2026, 11, 15), format: :long, locale: :fr))
    end
  end

  it "réserve l'aperçu à l'administration de l'entité" do
    sign_in("a.martin")
    get "/app/admin/visitor_types/#{type.public_id}/label_preview.pdf"
    expect(response.status).to be_in([ 403, 404 ])
  end
end
