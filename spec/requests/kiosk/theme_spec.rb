# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Thème du kiosque par entité (ADM-06)", :roles do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#2e7d32" }) }
  let(:globex) { create(:tenant, :globex) }
  let(:initech) { create(:tenant, name: "Initech SA") }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:png) { fake_png }
  let(:svg) { %(<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"><script>alert(2)</script><rect width="4" height="4"/></svg>) }

  before do
    map_groups!(acme)
    initech
  end

  def upload(name, content, type) = Rack::Test::UploadedFile.new(StringIO.new(content), type, original_filename: name)

  def theme_for(tenant)
    get "/kiosk/theme", params: { tenant: tenant.public_id }
    response.parsed_body
  end

  def configure_acme_theme!
    sign_in("b.keller")
    patch "/app/admin/sites/#{hall.public_id}",
          params: { settings: { colors: { primary: "#7a1f3d", accent: "#005a70" }, texts: { welcome: { fr: "Bienvenue chez Acme", de: "Willkommen bei Acme" } } },
                    logo: upload("logo.svg", svg, "image/svg+xml"), background: upload("fond.png", png, "image/png") }
    expect(response).to have_http_status(:ok), response.body
    # Point 18 de la V2 (lot 3, part « texts ») : le texte d'accueil enregistré n'atteint la tablette qu'à « Publier ».
    with_tenant(acme) { KioskPublication.publish!(hall.site_tenant_for(acme), author: nil) }
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "règle le thème d'Acme au back-office ; le kiosque du hall sert Acme et Globex chacun avec le sien" do
    configure_acme_theme!
    expect(response).to redirect_to("/kiosk")
    acme_theme = theme_for(acme)
    expect(acme_theme).to include("colors" => { "primary" => "#7a1f3d", "accent" => "#005a70" })
    expect(acme_theme.dig("texts", "welcome", "de")).to eq("Willkommen bei Acme")
    expect(acme_theme["assets"].keys).to contain_exactly("logo", "background")
    globex_theme = theme_for(globex)
    expect(globex_theme["colors"]).to eq("primary" => "#123456") # couleurs de l'entité (fabrique), pas d'Acme
    expect(globex_theme["assets"]).to eq({})
    expect(globex_theme.to_json).not_to include("Acme")
  end

  it "sert le logo SVG assaini, en bac à sable, chiffré au repos" do
    configure_acme_theme!
    get theme_for(acme).dig("assets", "logo")
    expect(response.media_type).to eq("image/svg+xml")
    expect(response.headers["Content-Security-Policy"]).to include("sandbox").and include("default-src 'none'")
    expect(response.headers["X-Content-Type-Options"]).to eq("nosniff")
    expect(response.body).to include("<rect")
    expect(response.body).not_to match(/script|onload/)
    blob = with_tenant(acme) { hall.site_tenant_for(acme).logo.blob }
    expect(File.binread(ActiveStorage::Blob.service.path_for(blob.key))).not_to include("<svg")
  end

  it "refuse une entité étrangère au site (404) et un fichier piégé ou trop gros (422)" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    get "/kiosk/theme", params: { tenant: initech.public_id }
    expect(response).to have_http_status(:not_found)
    get "/kiosk/theme/asset", params: { tenant: acme.public_id, kind: "logo" }
    expect(response).to have_http_status(:not_found)

    sign_in("b.keller")
    patch "/app/admin/sites/#{hall.public_id}", params: { logo: upload("logo.png", "<svg><g></svg>", "image/png") }
    expect(response).to have_http_status(:unprocessable_content)
    patch "/app/admin/sites/#{hall.public_id}", params: { background: upload("fond.svg", svg, "image/svg+xml") }
    expect(response).to have_http_status(:unprocessable_content)
    patch "/app/admin/sites/#{hall.public_id}", params: { logo: upload("gros.png", png + ("x" * 2.megabytes), "image/png") }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].join).to include("Logo")
  end

  # Refonte visuelle 27/11, point 22 : jugé sur le texte réellement affiché (blanc ou noir) ; #ffd54f prend le noir.
  it "refuse une couleur au contraste insuffisant" do
    allow(ColorContrast).to receive(:readable_ratio).and_return(1.8)
    sign_in("b.keller")
    patch "/app/admin/sites/#{hall.public_id}", params: { settings: { colors: { primary: "#ffd54f" } } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].join).to include("WCAG AA")
  end

  it "ne répond plus à un kiosque révoqué" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    kiosk.revoke!
    get "/kiosk/theme", params: { tenant: acme.public_id }, headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)
  end
end
