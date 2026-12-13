# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13, V2-12 (décision d'Axionyx du 03/12 00h47 : « un champ que l'accueil doit remplir ne reste
# pas caché sous la colonne collante »), REC-02, §7.5. « Sur site » en mode « numéro » : le champ « Badge n° » et son
# bouton ✓ sont visibles et utilisables SANS faire défiler le tableau, à 1024 et 1440 px :
# - site d'une seule entité : la colonne « Entité » n'est pas affichée (à toute largeur) ;
# - site partagé (plusieurs entités) : jusqu'à 1024 px, le champ passe dans la colonne d'actions (collante).
RSpec.describe "Sur site : champ « Badge n° » visible sans défiler (V2-13, V2-12)", :midday, :roles, type: :system do
  let(:acme) { create(:tenant, :acme, badge_mode: "number") }
  let(:globex) { create(:tenant, :globex) }

  before { map_groups!(acme) }

  def present!(tenant, site, first, last)
    with_tenant(tenant) do
      visitor = create(:visitor, first_name: first, last_name: last, company: "Laboratoires réunis de Suisse occidentale SA")
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago)
    end
  end

  # Aucun défilement horizontal (zones à défilement remises à gauche) ; le centre du champ et celui du bouton sont à eux.
  def usable_without_scrolling
    page.evaluate_script(<<~JS)
      (() => {
        document.querySelectorAll(".table-scroll").forEach((el) => (el.scrollLeft = 0));
        const visible = (el) => el && el.getBoundingClientRect().width > 0 && getComputedStyle(el).display !== "none";
        const input = [...document.querySelectorAll("[data-testid=badge-number-input]")].find(visible);
        const button = [...document.querySelectorAll("[data-action=badge-number-save]")].find(visible);
        if (!input || !button) return "champ ou bouton absent";
        window.scrollBy(0, input.getBoundingClientRect().top - innerHeight / 2);
        const at = (el) => { const r = el.getBoundingClientRect(); const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2); return hit && el.contains(hit); };
        return at(input) && at(button) ? "ok" : "recouvert ou hors de vue";
      })()
    JS
  end

  def headers = all("[data-testid='presence-rows'] thead th").map(&:text)

  # Largeur du tableau et colonnes recouvertes (en-têtes dont le centre n'est pas à eux), sans défilement horizontal.
  def table_state
    page.evaluate_script(<<~JS)
      (() => {
        const scroll = document.querySelector(".table-scroll"); if (scroll) scroll.scrollLeft = 0;
        const table = document.querySelector("[data-testid=presence-rows]");
        window.scrollTo(0, 0);
        const covered = [...table.querySelectorAll("thead th")].filter((th) => {
          const r = th.getBoundingClientRect(); if (r.width < 2) return false;
          const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2); return hit && !th.contains(hit);
        }).length;
        return { width: table.getBoundingClientRect().width, scroll: scroll ? scroll.scrollWidth - scroll.clientWidth : 0, covered };
      })()
    JS
  end

  def type_number(row_text, number)
    row = find("[data-testid='presence-rows'] tbody tr", text: row_text)
    field = row.all("[data-testid='badge-number-input']").find(&:visible?)
    field.fill_in(with: number)
    row.all("[data-action='badge-number-save']").find(&:visible?).click
  end

  # Geste réel du 03/12 (défaut 00h18) : à 1024 px, le message de confirmation et l'alerte de doublon s'affichaient DANS la
  # colonne d'actions (tableau élargi de 694 à 923 px, colonnes recouvertes, un mot par ligne). Ils sont désormais AU-DESSUS
  # du tableau (zone d'état, aria-live) : largeur inchangée après une saisie et un doublon, aucune colonne recouverte.
  { 1440 => 900, 1024 => 768 }.each do |width, height|
    [ false, true ].each do |shared|
      it "#{shared ? 'site partagé' : "site d'une seule entité"}, #{width} px : saisie et doublon sans élargir le tableau, message au-dessus" do
        site = if shared
          create(:site, name: "Hall commun", tenants: [ acme, globex ]).tap do |hall|
            [ acme, globex ].each { |t| st = hall.site_tenant_for(t); st.update!(settings: st.site_settings.merge(shared_registry: true).to_h) }
          end
        else
          create(:site, name: "Acme — siège", tenants: [ acme ])
        end
        present!(acme, site, "Anne-Sophie", "Wolfeschlegelsteinhausen-Bergerdorff")
        present!(acme, site, "Lukas", "Müller")
        page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: width, height: height }) }
        sign_in_through_ui("a.martin")
        visit "/app#/presence"
        expect(page).to have_css("[data-testid='badge-number-input']", wait: 10)
        before = table_state
        type_number("Müller", "1234")
        expect(page).to have_css("[data-testid='presence-badge-status']", text: "Badge n° 1234 enregistré pour Lukas Müller.")
        type_number("Wolfeschlegelsteinhausen", "1234")
        expect(page).to have_css("[data-testid='presence-badge-status'] [role='alert']", text: "1234")
        expect(page).to have_no_css("[data-testid='presence-rows'] [role='alert'], [data-testid='presence-rows'] [role='status']")
        after = table_state
        expect(after["width"]).to be_within(1).of(before["width"])
        expect([ after["scroll"], after["covered"] ]).to eq([ 0, 0 ])
      end
    end
  end

  # Contrôle de code c10 (03/12) : sur site partagé, le champ existe dans la colonne « Badge » (au-delà de 1024 px) et dans la
  # colonne d'actions (jusqu'à 1024 px) ; une saisie en cours suit le changement de largeur.
  it "site partagé : une saisie en cours suit le passage de 1440 à 1024 px" do
    hall = create(:site, name: "Hall commun", tenants: [ acme, globex ])
    present!(acme, hall, "Lukas", "Müller")
    page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: 1440, height: 900 }) }
    sign_in_through_ui("a.martin")
    visit "/app#/presence"
    row = find("[data-testid='presence-rows'] tbody tr", text: "Müller")
    row.all("[data-testid='badge-number-input']").find(&:visible?).fill_in(with: "77")
    page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: 1024, height: 768 }) }
    expect(row.all("[data-testid='badge-number-input']").find(&:visible?).value).to eq("77")
  end

  { 1440 => 900, 1024 => 768 }.each do |width, height|
    it "site d'une seule entité, #{width} px : pas de colonne « Entité », champ et ✓ utilisables sans défiler" do
      site = create(:site, name: "Acme — siège", tenants: [ acme ])
      present!(acme, site, "Maximilian-Alexander", "von Hohenzollern-Sigmaringen")
      page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: width, height: height }) }
      sign_in_through_ui("a.martin")
      visit "/app#/presence"
      expect(page).to have_css("[data-testid='badge-number-input']", wait: 10)
      expect(headers).not_to include("ENTITÉ", "Entité")
      expect(usable_without_scrolling).to eq("ok")
    end

    it "site partagé, #{width} px : champ et ✓ utilisables sans défiler" do
      hall = create(:site, name: "Hall commun", tenants: [ acme, globex ])
      [ acme, globex ].each do |tenant|
        st = hall.site_tenant_for(tenant)
        st.update!(settings: st.site_settings.merge(shared_registry: true).to_h)
      end
      present!(acme, hall, "Anne-Sophie", "Wolfeschlegelsteinhausen-Bergerdorff")
      present!(globex, hall, "Lukas", "Müller")
      page.driver.with_playwright_page { |pw| pw.set_viewport_size({ width: width, height: height }) }
      sign_in_through_ui("a.martin")
      visit "/app#/presence"
      expect(page).to have_css("[data-testid='presence-rows']", text: "Müller", wait: 10)
      expect(usable_without_scrolling).to eq("ok")
    end
  end
end
