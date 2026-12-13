# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-01, KIO-14, OPT-02, ADM-16, CDC §7.5.
# (relecture du guide du 29/11, p. 14, 116, 153) : sur la borne en iPad 1024×768, le message
# « Tablette « … » activée. » était posé dans le flux AU-DESSUS d'un écran qui fait déjà toute la hauteur visible sous le
# bandeau de démonstration : il repoussait la page et coupait le pied du panneau (nom du site et de l'entrée). Le pied
# reste ENTIER dans la fenêtre, message affiché ou non, et la page ne défile pas ; le message reste annoncé (role=status).
RSpec.describe "Borne : le message d'activation ne coupe pas le pied du panneau", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) do
    create(:site, name: "Siège — Combe-Aubert", tenants: [ acme ],
                  entrances: [ { "key" => "main", "name_i18n" => { "fr" => "Entrée principale" } },
                               { "key" => "quai", "name_i18n" => { "fr" => "Quai des livraisons" } } ])
  end

  before { allow(Seuil::Demo).to receive(:enabled?).and_return(true) }

  def resize(width, height) = page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: width, height: height) }

  # Pied (nom du site et entrée) : position dans la fenêtre, sans défiler ; hauteur de la page.
  def footer_box
    page.evaluate_script(<<~JS)
      (() => { window.scrollTo(0, 0);
        const el = document.querySelector('.kiosk-site'), b = el.getBoundingClientRect();
        return { top: b.top, bottom: b.bottom, height: window.innerHeight, scroll: document.documentElement.scrollHeight }; })()
    JS
  end

  def expect_footer_whole!(label)
    box = footer_box
    expect(box["bottom"]).to be <= box["height"] + 0.5, "#{label} : pied coupé, #{box['top'].round}→#{box['bottom'].round} pour #{box['height']}"
    expect(box["scroll"]).to be <= box["height"] + 1, "#{label} : la page défile (#{box['scroll']} px pour #{box['height']})"
  end

  { [ 1024, 768, :ipad_landscape ] => "paysage", [ 768, 1024, :ipad_portrait ] => "portrait" }.each do |(width, height, driver), orientation|
    it "#{orientation} #{width}×#{height} : message affiché, pied entier ; message retiré, pied entier" do
      driven_by driver
      resize(width, height)
      activate_kiosk(create(:kiosk, name: "Tablette du hall", site: site, entrance_key: "quai"))
      expect(page).to have_css(".seuil-demo-banner")
      expect(page).to have_css("body > .flash[role=status]", text: "Tablette « Tablette du hall » activée.")
      expect(page).to have_css(".kiosk-site", text: "Siège — Combe-Aubert — Quai des livraisons")
      FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
      page.driver.with_playwright_page do |pw|
        pw.screenshot(path: Rails.root.join("tmp/recette/captures/n89-#{orientation}-message.png").to_s, scale: "css", animations: "disabled")
      end
      expect_footer_whole!("avec le message")

      expect(page).to have_no_css("body > .flash", wait: 12)
      expect_footer_whole!("sans le message")
    end
  end
end
