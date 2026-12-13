# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-01, VIS-16, §7.5 (constat d'Axionyx cadré par Axionyx le 28/11 20h18, lot fix2). À
# 390 px, la barre du haut tronquait « Initech SA » en « I… » : on ne savait plus dans quelle entité on travaille. Sous
# 480 px, le nom de l'entité a la priorité (entier, ou au moins 12 caractères avant troncature ; nom complet en
# info-bulle et dans le nom accessible) ; la pastille « N à approuver » devient une icône avec un badge chiffré, nom
# accessible « N à approuver » gardé, cible ≥ 44 px ; aucun débordement horizontal ; marge droite de 16 px (avatar).
# Captures : tmp/recette/captures.
RSpec.describe "Barre du haut sur téléphone : nom de l'entité lisible", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      create(:visit, site: site, visitor_type: type, host_user: create(:user, name: "Hôte Approbation"), status: VisitApproval::STATUS,
                     scheduled_at: 2.days.from_now)
    end
  end

  def brand_metrics
    page.evaluate_script(<<~JS)
      (() => {
        const el = document.querySelector(".topbar .brand-name");
        const doc = document.documentElement;
        return { text: el.textContent.trim(), title: el.getAttribute("title"), clipped: el.scrollWidth > el.clientWidth + 1 || el.scrollHeight > el.clientHeight + 1,
                 width: el.getBoundingClientRect().width, overflow: doc.scrollWidth > window.innerWidth,
                 rightGap: Math.round(window.innerWidth - document.querySelector("[data-testid='account-menu']").getBoundingClientRect().right) };
      })()
    JS
  end

  def pill_metrics
    page.evaluate_script(<<~JS)
      (() => {
        const el = document.querySelector("[data-testid='approvals-pending']");
        const r = el.getBoundingClientRect();
        const label = el.querySelector(".topbar-count-label");
        const badge = el.querySelector(".topbar-count-badge");
        return { name: el.getAttribute("aria-label"), w: r.width, h: r.height,
                 labelShown: !!label && getComputedStyle(label).display !== "none", badge: badge && getComputedStyle(badge).display !== "none" ? badge.textContent.trim() : null,
                 icon: !!el.querySelector("svg") && getComputedStyle(el.querySelector("svg")).display !== "none" };
      })()
    JS
  end

  [ "Initech SA", "Acme SA — siège" ].each do |name|
    it "garde « #{name} » lisible à 360, 390 et 414 px, pastille en icône et badge, sans débordement" do
      acme.update!(name: name)
      sign_in_through_ui("b.keller")
      expect(page).to have_css("[data-testid='signed-in']", visible: :all)
      [ 360, 390, 414 ].each do |width|
        page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: width, height: 844) }
        expect(page).to have_css("[data-testid='approvals-pending'] .topbar-count-badge", text: "1")
        brand = brand_metrics
        expect(brand).to include("text" => name, "title" => name, "clipped" => false, "overflow" => false), "#{width} px : #{brand.inspect}"
        expect(brand["rightGap"]).to eq(16), "#{width} px : marge droite #{brand['rightGap']} px" # remarque d'Axionyx du 28/11 20h31
        pill = pill_metrics
        expect(pill).to include("name" => "1 à approuver", "labelShown" => false, "badge" => "1", "icon" => true), "#{width} px : #{pill.inspect}"
        expect([ pill["w"], pill["h"] ]).to all(be >= 44)
        page.save_screenshot(Rails.root.join("tmp/recette/captures/topbar_#{name.parameterize}_#{width}.png").to_s)
      end
    end
  end

  it "garde la pastille en toutes lettres sur un écran large" do
    acme.update!(name: "Initech SA")
    sign_in_through_ui("b.keller")
    page.driver.with_playwright_page { |playwright| playwright.set_viewport_size(width: 1280, height: 800) }
    expect(page).to have_css("[data-testid='approvals-pending']", text: "1 à approuver")
    expect(pill_metrics).to include("labelShown" => true, "badge" => nil)
  end
end
