# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-03 (information du visiteur au kiosque : texte de confidentialité par entité). Sur un site
# partagé, chaque entité porte SON texte, dans chacune de ses langues ; repli sur sa langue par défaut.
RSpec.describe "Kiosque : texte de confidentialité par entité (RGPD-03)" do
  let(:acme) { create(:tenant, :acme, locales: %w[fr de], privacy_text: { "fr" => "Acme traite vos données." }) }
  let(:globex) { create(:tenant, :globex, locales: %w[fr en], privacy_text: { "fr" => "Globex : vos données.", "en" => "Globex: your data." }) }
  let(:hall) { create(:site, tenants: [ acme, globex ]) }

  it "sert le texte de chaque entité dans ses langues, sans mélanger les entités" do
    post "/kiosk/activate", params: { code: create(:kiosk, site: hall).issue_activation_code! }
    get "/kiosk/state"
    privacy = response.parsed_body["tenants"].to_h { |t| [ t["name"], t["privacy"] ] }
    expect(privacy).to eq("Acme SA" => { "fr" => "Acme traite vos données.", "de" => "Acme traite vos données." },
                          "Globex SA" => { "fr" => "Globex : vos données.", "en" => "Globex: your data." })
  end

  it "ne sert aucun texte quand l'entité n'en a pas rédigé (le kiosque affiche alors le texte par défaut)" do
    acme.update!(privacy_text: nil)
    post "/kiosk/activate", params: { code: create(:kiosk, site: create(:site, tenants: [ acme ])).issue_activation_code! }
    get "/kiosk/state"
    expect(response.parsed_body["tenants"].first["privacy"]).to eq({})
  end
end
