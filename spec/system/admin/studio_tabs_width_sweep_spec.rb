# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (Studio de 1024 à 1440 px). Revue de 94110ffe (12/12, point d) : la grille du Studio a
# changé pour l'onglet Parcours (tablette de 380 à 320 px) ; les autres onglets (Apparence, Textes) sont balayés aux
# mêmes largeurs : rien ne déborde de la page ni de la zone de travail.
RSpec.describe "Studio : onglets Apparence et Textes sans débordement de 1024 à 1440 px", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  # Débordement : la page défile en largeur, ou un élément visible sort à droite de la zone de travail sans être dans un
  # conteneur qui défile ou rogne (la tablette simulée, mise à l'échelle, reste dans son cadre).
  let(:overflow_js) do
    <<~JS
      (() => {
        const ws = document.querySelector(".studio-workspace").getBoundingClientRect();
        const clipped = (el) => { for (let p = el.parentElement; p; p = p.parentElement) {
          if (p.matches(".studio-workspace")) return false;
          if (getComputedStyle(p).overflowX !== "visible") return true; } return false; };
        const out = [...document.querySelectorAll(".studio-workspace *")]
          .filter((el) => el.getClientRects().length && !clipped(el) && el.getBoundingClientRect().right > ws.right + 1)
          .map((el) => (el.className?.baseVal ?? el.className) || el.tagName).slice(0, 5);
        return { page: document.documentElement.scrollWidth - document.documentElement.clientWidth, out };
      })()
    JS
  end

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  it "1024, 1181 et 1440 px : Apparence et Textes, aucun débordement" do
    sign_in_through_ui("b.keller")
    [ 1024, 1181, 1440 ].each do |width|
      page.current_window.resize_to(width, 900)
      %w[Apparence Textes].each do |tab|
        visit "/app#/admin/studio"
        expect(page).to have_css(".studio-kiosks")
        within(".studio-tabs") { click_button tab }
        expect(page).to have_css(".studio-workspace .studio-work")
        sleep 0.5
        m = page.evaluate_script(overflow_js)
        page.save_screenshot(Rails.root.join("tmp/recette/captures/studio-#{tab.downcase}-#{width}.png").to_s)
        expect([ m["page"] <= 0, m["out"] ]).to eq([ true, [] ]), "#{width} px #{tab} : #{m.inspect}"
      end
    end
  end
end
