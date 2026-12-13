# frozen_string_literal: true

require "rails_helper"

# Relecture PC2 : aucune réponse du kiosque ne doit rester dans le cache HTTP de la tablette après l'effacement
# des 60 s (KIO-08) ; seuls le logo et le fond du thème, non personnels, peuvent l'être.
RSpec.describe "Kiosque : réponses jamais mises en cache (KIO-08, KIO-09)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
  end

  # V2-3 : la recherche par nom est remplacée par l'identification par e-mail (rendez-vous, départ, déjà venu·e).
  it "répond Cache-Control: no-store sur l'état, les identifications par e-mail, les hôtes et la coquille" do
    [ [ :get, "/kiosk/state", {} ], [ :post, "/kiosk/arrivals/by_email", { email: "x@exemple.ch" } ], [ :post, "/kiosk/hosts", { q: "fav" } ],
      [ :post, "/kiosk/departures/by_email", { email: "x@exemple.ch" } ], [ :post, "/kiosk/returning", { email: "x@exemple.ch" } ],
      [ :get, "/kiosk", {} ] ].each do |verb, path, query|
      send(verb, path, params: query.merge(tenant: acme.public_id))
      expect(response.headers["Cache-Control"]).to include("no-store"), "#{path} → #{response.headers['Cache-Control']}"
    end
  end

  it "laisse le logo du thème en cache privé" do
    site.site_tenant_for(acme).logo.attach(io: StringIO.new(fake_png), filename: "logo.png", content_type: "image/png")
    get "/kiosk/theme/asset", params: { tenant: acme.public_id, kind: "logo" }
    expect(response.headers["Cache-Control"]).to include("private").and include("max-age=86400")
    expect(response.headers["Cache-Control"]).not_to include("no-store")
  end
end
