# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 E1 (la tablette simulée montre ce qu'on prépare), V2-18 E1 (enregistrer n'est pas publier) ;
# regeste du lot 4 sur 235a6e23 (03/12 01h29) et décision Axionyx 02h31 : le jumeau du Studio montre le BROUILLON
# (preview du serveur), une bascule montre la version publiée, et après « Publier » il se met à jour sans recharger.
RSpec.describe "Studio de la tablette : le jumeau montre le brouillon (V2-17/18)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:site_tenant) { site.site_tenant_for(acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    site_tenant.update_settings!("colors" => { "primary" => "#b45309" })
    with_tenant(acme) { KioskPublication.publish!(site_tenant.reload, author: nil) } # publiée : #b45309
    site_tenant.reload.update_settings!("colors" => { "primary" => "#1d4ed8" }) # brouillon : #1d4ed8
  end

  def twin_primary
    frame = find("iframe.tablet-twin__screen", wait: 10)
    within_frame(frame) do
      expect(page).to have_css("#kiosk .kiosk-screen", wait: 10)
      page.evaluate_script("getComputedStyle(document.querySelector('.kiosk-screen')).getPropertyValue('--primary')").strip
    end
  end

  # Le jumeau est remonté après une publication (nouvelle version servie) : relu jusqu'à la couleur attendue.
  def expect_twin_primary(color)
    deadline = Time.current + 15
    value = nil
    until value == color || Time.current > deadline
      value = begin
        twin_primary
      rescue Playwright::Error, Capybara::ElementNotFound
        nil
      end
      sleep 0.2 unless value == color
    end
    expect(value).to eq(color)
  end

  def open_studio
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    expect(page).to have_css("h1", text: "Studio de la tablette")
  end

  it "montre le brouillon, la version publiée sur demande, puis la nouvelle version sans recharger la page" do
    open_studio
    expect_twin_primary("#1d4ed8")
    click_button "Voir la version publiée"
    expect(page).to have_button("Voir le brouillon")
    expect_twin_primary("#b45309")
    page.execute_script("window.__sameStudioPage = true")

    find("[data-testid='open-publish']").click
    within("dialog[open]") do
      choose "Maintenant"
      click_button "Publier maintenant"
    end
    expect(page).to have_css("[data-testid='draft-status']", text: "Brouillon identique à la version publiée n°3")
    expect_twin_primary("#1d4ed8") # version publiée, relue sans recharger
    expect(page.evaluate_script("window.__sameStudioPage")).to be(true)
  end
end
