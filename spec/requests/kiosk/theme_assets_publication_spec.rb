# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 E1 (enregistrer ne change rien sur la tablette), ADM-06 (logo et fond de l'entité sur le
# site) ; DECISIONS Axionyx 03/12 03h52 : TOUT ce que la tablette affiche attend « Publier ». Logo et image de fond sont
# figés dans la part apparence (second logo compris, DECISIONS 04h17) : changés sur la fiche → tablette inchangée (même fichier, même octets) → « Publier » →
# pris ; un retour arrière ressert le fichier de la version reprise ; le fichier d'une autre entité n'est jamais servi.
RSpec.describe "Kiosque : logo et fond attendent « Publier » (V2-18, DECISIONS 03h52)" do
  include ActiveJob::TestHelper

  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, tenants: [ acme, globex ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:kiosk) { create(:kiosk, site: site) }

  def svg(fill)
    %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 4"><rect width="4" height="4" fill="#{fill}"/></svg>)
  end

  def attach!(kind, body, type = "image/svg+xml")
    perform_enqueued_jobs do # purge de l'ancien fichier VRAIMENT exécutée (Active Storage purge_later)
      site_tenant.public_send(kind).attach(io: StringIO.new(body), filename: "#{kind}.svg", content_type: type)
    end
  end

  def publish! = with_tenant(acme) { KioskPublication.publish!(site_tenant.reload, author: nil) }

  def served(kind)
    get "/kiosk/state"
    url = response.parsed_body["tenants"].find { |t| t["public_id"] == acme.public_id }.dig("theme", "assets", kind)
    return nil unless url

    get url
    expect(response).to have_http_status(:ok)
    response.body
  end

  before do
    attach!(:logo, svg("red"))
    attach!(:background, "\x89PNG\r\n\x1a\nAAAA".b, "image/png")
    publish!
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "logo et fond changés sur la fiche : tablette inchangée jusqu'à « Publier », puis les nouveaux" do
    old_background = served("background")
    expect(served("logo")).to include("red")

    attach!(:logo, svg("blue"))
    attach!(:background, "\x89PNG\r\n\x1a\nBBBB".b, "image/png")
    expect(served("logo")).to include("red") # enregistré, pas publié : le fichier publié, même effacé de la fiche
    expect(served("background")).to eq(old_background)

    publish!
    expect(served("logo")).to include("blue")
    expect(served("background")).to include("BBBB")
  end

  it "second logo (pour l'autre fond, DECISIONS 04h17) : attend « Publier » comme le premier" do
    attach!(:logo_alt, svg("white"))
    expect(served("logo_alt")).to be_nil # ajouté sur la fiche, pas publié
    publish!
    expect(served("logo_alt")).to include("white")
  end

  it "logo retiré de la fiche : la tablette le garde jusqu'à « Publier », puis n'en a plus" do
    perform_enqueued_jobs { site_tenant.logo.purge_later }
    expect(served("logo")).to include("red")
    publish!
    expect(served("logo")).to be_nil
  end

  it "retour arrière : ressert le logo de la version reprise, même remplacé sur la fiche" do
    first = with_tenant(acme) { KioskRelease.for_site(site).newest_first.first }
    attach!(:logo, svg("blue"))
    publish!
    expect(served("logo")).to include("blue")
    with_tenant(acme) { KioskPublication.restore!(first.reload, by: nil) }
    expect(served("logo")).to include("red")
  end

  it "ne sert jamais le fichier gardé par une version d'une autre entité" do
    red = served("logo")
    globex_link = site.site_tenant_for(globex)
    with_tenant(globex) { KioskPublication.publish!(globex_link, author: nil) }
    version = with_tenant(acme) { KioskRelease.for_site(site).newest_first.first.part("appearance").dig("assets", "logo") }
    get "/kiosk/theme/asset", params: { tenant: globex.public_id, kind: "logo", v: version }
    expect(response).to have_http_status(:not_found)
    expect(red).to include("red")
  end
end
