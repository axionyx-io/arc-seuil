# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 E1 ; démo V2 du 07/12 : « initial » seulement tant que personne
# n'a rien enregistré depuis la n°1 « accueil d'avant le Studio » ; une couleur changée, un brouillon de mise en page
# enregistré, ou une version publiée par un humain l'éteignent. Lecture pure.
RSpec.describe "Publication de la tablette : brouillon proposé après la bascule (V2-18)", :roles do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let(:site) { create(:site, tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:site_tenant) { site.site_tenant_for(acme) }

  before do
    map_groups!(acme)
    KioskPublication.publish_initial!(site_tenant)
    sign_in("b.keller")
  end

  def draft = (get("/app/admin/kiosk_releases", params: { site: site.public_id }) && response.parsed_body["draft"])

  it "après la bascule : initial (et changé), sans rien écrire" do
    count = with_tenant(acme) { KioskRelease.count }
    expect(draft).to include("initial" => true, "changed_since_published" => true)
    expect(with_tenant(acme) { KioskRelease.count }).to eq(count)
    expect(with_tenant(acme) { KioskLayout.count }).to eq(0)
  end

  it "une couleur de l'entité changée : plus initial" do
    acme.update!(colors: { "primary" => "#7e22ce" })
    expect(draft).to include("initial" => false, "changed_since_published" => true)
  end

  it "un brouillon de mise en page enregistré : plus initial" do
    with_tenant(acme) { KioskLayout.draft_for(site_tenant).save! }
    expect(draft).to include("initial" => false, "changed_since_published" => true)
  end

  it "après une publication par un humain : plus initial, identique" do
    with_tenant(acme) { KioskPublication.publish!(site_tenant, author: nil) }
    expect(draft).to include("initial" => false, "changed_since_published" => false)
  end
end
