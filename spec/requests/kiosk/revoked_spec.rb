# frozen_string_literal: true

require "rails_helper"

# Plan du lot 1 §4.5 : une tablette révoquée n'obtient plus rien d'aucune route du kiosque. La spec boucle sur les
# routes `/kiosk` déclarées dans spec/isolation/routes.yml (routes_spec garantit que toute route y figure) : une
# route ajoutée plus tard est donc testée sans qu'on y pense. Seules les routes qui ne demandent pas de jeton
# d'appareil sont exclues, chacune avec sa raison.
KIOSK_ROUTES_WITHOUT_DEVICE = {
  "GET /kiosk/activate" => "écran d'activation (aucun jeton par définition)",
  "POST /kiosk/activate" => "échange d'un code d'activation (aucun jeton par définition)",
  "GET /kiosk/service-worker" => "fichier statique public, sans donnée",
  "GET /kiosk/preview/:token" => "jeton d'aperçu signé, sans appareil (refus testés dans preview_spec)",
  "GET /kiosk/design/:token" => "jeton de la tablette simulée du Studio, sans appareil (refus testés dans design_frame_spec)"
}.freeze

RSpec.describe "Kiosque révoqué : 401 sans écriture sur toutes les routes /kiosk (plan §4.5)" do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:routes) do
    YAML.safe_load_file(Rails.root.join("spec/isolation/routes.yml"), symbolize_names: true).fetch(:routes)
        .map { |entry| entry[:route] }.select { |route| route.split.last.start_with?("/kiosk") }
  end

  def counts
    with_tenant(acme) { [ Visit.count, Visitor.count, CheckIn.count, Signature.count, Notification.count ] }
  end

  it "refuse chaque route du kiosque à une tablette révoquée, sans rien écrire", :frozen_clock do
    with_tenant(acme) { VisitorType.install_defaults! }
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    expect(response).to redirect_to("/kiosk")
    kiosk.revoke!
    before = counts

    checked = (routes - KIOSK_ROUTES_WITHOUT_DEVICE.keys).map do |route|
      Rack::Attack.cache.store.clear
      verb, path = route.split
      process(verb.downcase.to_sym, path.gsub(/:\w+/, "x"), params: { tenant: acme.public_id, q: "cur", token: "x" },
                                                            headers: { "Accept" => "application/json" })
      [ route, response.status ]
    end

    expect(checked.reject { |_, status| status == 401 }).to eq([])
    expect(checked.size).to be >= 13 # routes du kiosque à jeton d'appareil à la fin du lot 1
    expect(KIOSK_ROUTES_WITHOUT_DEVICE.keys - routes).to eq([]) # aucune exclusion obsolète
    expect(counts).to eq(before)
  ensure
    Rack::Attack.cache.store.clear
  end
end
