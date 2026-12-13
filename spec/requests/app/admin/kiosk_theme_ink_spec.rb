# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-03, ADM-06, KIO-01 (refonte visuelle 27/11, point 22 : personnaliser le kiosque par
# l'interface, contraste AA contrôlé à l'enregistrement). Depuis ADR-0027 (étape 3), le bandeau du kiosque et le lien
# visiteur posent sur la couleur de l'entité le texte blanc OU noir qui contraste le plus (lib/contrast.ts, onColor) ;
# le serveur jugeait encore contre le blanc seul et refusait des couleurs de marque que l'écran affiche lisiblement
# (ex. #1e9183 : 3,87:1 en blanc, 5,43:1 en noir). Le contrôle porte désormais sur le texte réellement affiché, et son
# message nomme la couleur dans la langue de l'écran, jamais la clé technique (« primary »).
RSpec.describe "Thème du kiosque : contraste du texte réellement affiché (ADM-06, KIO-01)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:acme_hq) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  it "choisit l'encre du bandeau comme le kiosque (blanc ou noir, la plus contrastée)" do
    expect([ ColorContrast.ink("#1e9183"), ColorContrast.readable_ratio("#1e9183") ]).to eq([ "#000000", 5.43 ])
    expect([ ColorContrast.ink("#1f4e79"), ColorContrast.readable_ratio("#1f4e79") ]).to eq([ "#ffffff", 8.66 ])
    expect(ColorContrast.ink("#ffd54f")).to eq("#000000")
  end

  it "enregistre sur un site une couleur de marque lisible avec le texte noir" do
    sign_in("b.keller")
    patch "/app/admin/sites/#{acme_hq.public_id}", params: { settings: { colors: { primary: "#1e9183" } } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(acme_hq.site_tenant_for(acme).theme[:colors]).to include("primary" => "#1e9183")
  end

  it "enregistre la même couleur pour l'entité" do
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { colors: { primary: "#1e9183" } } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(acme.reload.colors).to eq("primary" => "#1e9183")
  end

  it "refuse encore une couleur dont le texte affiché resterait sous 4,5:1, en nommant la couleur" do
    allow(ColorContrast).to receive(:readable_ratio).and_return(3.2)
    sign_in("b.keller")
    patch "/app/admin/sites/#{acme_hq.public_id}", params: { settings: { colors: { primary: "#1e9183" } } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    message = response.parsed_body["details"].join
    expect(message).to include("Couleur principale", "3.2:1", "4.5:1")
    expect(message).not_to include("primary")
    patch "/app/admin/tenant", params: { tenant: { colors: { primary: "#1e9183" } } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].join).to include("Couleur principale : contraste 3.2:1 avec le texte du bandeau")
  end
end
