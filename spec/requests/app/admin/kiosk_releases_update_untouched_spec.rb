# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 E1 (enregistrer ne change rien sur la tablette), ADM-06 ; DECISIONS Axionyx 03/12 03h52
# (logo et fond attendent « Publier ») ; geste final du 08/12 04h33 et revue Axionyx de d89f56db (05h18), décision
# Axionyx 03h49. Une version figée par le socle G (apparence d'avant le Studio, SANS « assets ») servait le logo et le fond
# de la FICHE en direct : sur une démo migrée, changer le logo le montrait sur la tablette sans « Publier », et le Studio
# disait « Brouillon modifié » sans que le client ait rien touché. La complétion (publish_initial!, migrations
# 20261207160000 et 20261208050000) fige maintenant les fichiers servis à cet instant : rien ne change à l'écran, puis un
# logo ou un fond changé attend « Publier » et le Studio le dit « modifié ».
RSpec.describe "Publication de la tablette : version d'avant les fichiers figés, complétée (V2-18)", :roles do
  include ActiveJob::TestHelper

  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let(:site) { create(:site, tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:kiosk) { create(:kiosk, site: site) }

  def svg(fill) = %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 4"><rect width="4" height="4" fill="#{fill}"/></svg>)

  def attach!(kind, body, type = "image/svg+xml")
    perform_enqueued_jobs { site_tenant.public_send(kind).attach(io: StringIO.new(body), filename: "#{kind}.bin", content_type: type) }
  end

  # Version n°1 telle que le socle G la figeait : l'apparence servie, sans les fichiers (« assets », ajoutés par F).
  def release_frozen_by_g
    with_tenant(acme) do
      appearance = KioskPublication.instance_variable_get(:@parts).fetch(:appearance)
      legacy = JSON.parse(appearance.served_now(site_tenant.reload).to_json).except("assets")
      KioskRelease.create!(site: site, number: 1, snapshot: { "schema" => KioskRelease::SCHEMA, "parts" => { "appearance" => legacy } },
                           state: "published", publish_at: 1.hour.ago, published_at: 1.hour.ago)
    end
  end

  def complete! = KioskPublication.publish_initial!(site_tenant.reload) # ce que font les migrations de complétion

  def served(kind)
    get "/kiosk/state"
    url = response.parsed_body["tenants"].find { |t| t["public_id"] == acme.public_id }.dig("theme", "assets", kind)
    return nil unless url

    get url
    expect(response).to have_http_status(:ok)
    response.body
  end

  def draft
    sign_in("b.keller")
    get("/app/admin/kiosk_releases", params: { site: site.public_id })
    response.parsed_body["draft"]
  end

  before do
    map_groups!(acme)
    attach!(:logo, svg("red"))
    attach!(:background, "\x89PNG\r\n\x1a\nAAAA".b, "image/png")
    release_frozen_by_g
  end

  it "la complétion fige les fichiers servis à cet instant (part apparence AVEC assets), sans rien changer à l'écran" do
    completed = complete!
    expect(completed.snapshot["parts"].keys.sort).to eq(%w[appearance journeys texts])
    expect(completed.snapshot.dig("parts", "appearance", "assets")).to eq(site_tenant.reload.theme[:assets].to_h.stringify_keys)
    expect(complete!).to be_nil # idempotente : rien de plus à compléter
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    expect(served("logo")).to include("red")
  end

  it "mise à jour sans modification du client : le Studio dit « proposé non encore publié » (initial)" do
    complete!
    expect(draft).to include("initial" => true, "changed_since_published" => true)
  end

  it "logo SEUL changé après la mise à jour : tablette inchangée jusqu'à « Publier », Studio « modifié »" do
    complete!
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    attach!(:logo, svg("blue"))
    expect(served("logo")).to include("red")
    expect(draft).to include("initial" => false, "changed_since_published" => true)
    with_tenant(acme) { KioskPublication.publish!(site_tenant.reload, author: nil) }
    expect(served("logo")).to include("blue")
  end

  it "fond SEUL changé après la mise à jour : tablette inchangée jusqu'à « Publier », Studio « modifié »" do
    complete!
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    before_change = served("background")
    attach!(:background, "\x89PNG\r\n\x1a\nBBBB".b, "image/png")
    expect(served("background")).to eq(before_change)
    expect(draft).to include("initial" => false, "changed_since_published" => true)
    with_tenant(acme) { KioskPublication.publish!(site_tenant.reload, author: nil) }
    expect(served("background")).to include("BBBB")
  end
end
