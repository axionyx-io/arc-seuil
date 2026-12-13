# frozen_string_literal: true

require "rails_helper"

# URG-03 (critère de sortie : exercice à deux points de rassemblement) : deux smartphones, un par point ; un marquage
# fait sur l'un apparaît sur l'autre en moins de 5 s par le WebSocket ; compteurs justes ; pas de défilement
# horizontal à 390 px.
RSpec.describe "Sécurité : appel nominal à deux points de rassemblement (URG-03)", :realtime, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:hall) do
    create(:site, name: "Hall commun", tenants: [ acme, globex ],
                  assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking nord" } },
                                     { "key" => "parc", "name_i18n" => { "fr" => "Parc" } } ])
  end
  let!(:curie) { with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: "Marie", last_name: "Curie")) } }
  let!(:planck) { with_tenant(globex) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, first_name: "Max", last_name: "Planck")) } }
  let!(:evacuation) { with_tenant(acme) { create(:evacuation, site: hall, drill: true) } }

  before { map_groups!(acme) }

  def open_point(point)
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 390, height: 844) }
    sign_in_through_ui("c.rossi")
    visit "/app#/evacuations/#{evacuation.public_id}/roll-call?point=#{point}"
    expect(page).to have_css("[data-testid='banner-drill']", text: "EXERCICE")
    expect(page).to have_css("[data-testid='roll-call-counters'][data-live='true']", wait: 10)
  end

  def row(check_in) = "[data-check-in='#{check_in.public_id}']"

  # Capture de recette (tmp/recette/captures), régénérée à chaque passage.
  def capture(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/#{name}.png").to_s, animations: "disabled") }
  end

  it "synchronise les marquages entre deux points en moins de 5 s, compteurs justes" do
    Capybara.using_session(:parking) { open_point("parking") }
    Capybara.using_session(:parc) { open_point("parc") }

    Capybara.using_session(:parking) do
      find("#{row(curie)} button").click
      expect(page).to have_css("#{row(curie)}[data-state='safe']", text: "Parking nord")
    end
    Capybara.using_session(:parc) do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      expect(page).to have_css("#{row(curie)}[data-state='safe']", text: "Parking nord", wait: 5)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
      find("#{row(planck)} button").click
      expect(page).to have_css("[data-testid='safe-count']", text: "2").and have_css("[data-testid='missing-count']", text: "0")
      expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to be(true)
    end
    Capybara.using_session(:parking) do
      expect(page).to have_css("#{row(planck)}[data-state='safe']", text: "Parc", wait: 5)
      expect(page).to have_css("[data-testid='safe-count']", text: "2")
      capture("smartphone-appel-point-parking")
    end
    Capybara.using_session(:parc) { capture("smartphone-appel-point-parc") }
    expect(ActsAsTenant.without_tenant { RollCallMark.where(evacuation: evacuation).pluck(:assembly_point).sort }).to eq(%w[parc parking])
  end
end
