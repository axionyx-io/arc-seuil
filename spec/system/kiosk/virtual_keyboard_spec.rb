# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-03, KIO-04, KIO-07, CDC §7.5. (ordre d'Axionyx du 28/11, lot C ;
# relecture du guide illustré) : sur un iPad en paysage, le clavier virtuel ouvert sur « Ou tapez votre nom » couvrait la 1re
# ligne de résultat. Chromium n'ouvre pas de clavier virtuel : la spec remplace window.visualViewport par une fenêtre
# visible réduite, comme iPadOS quand le clavier s'ouvre (hauteur 768 → 420 en paysage, 1024 → 690 en portrait), puis
# envoie « resize ». Le champ et la 1re ligne de résultat doivent être dans la partie visible, pour la recherche d'un
# attendu, d'un hôte et d'un présent. À confirmer sur iPad réel (profil tls, docs/installation.md).
RSpec.describe "Kiosque : clavier virtuel ouvert, la 1re ligne de résultat reste visible", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Siège — Exemple", tenants: [ acme ]) }

  # Fenêtre visible simulée : visualViewport.height suit window.__keyboardViewport (sinon la fenêtre entière).
  let(:fake_visual_viewport) do
    <<~JS
    (() => { const target = new EventTarget();
      const vv = Object.assign(target, { offsetTop: 0, offsetLeft: 0, pageTop: 0, pageLeft: 0, scale: 1 });
      Object.defineProperty(vv, 'height', { get: () => window.__keyboardViewport ?? window.innerHeight });
      Object.defineProperty(vv, 'width', { get: () => window.innerWidth });
      Object.defineProperty(window, 'visualViewport', { get: () => vv, configurable: true }); })();
    JS
  end

  before do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      visit = create(:visit, site: site, scheduled_at: Time.current, host_user: create(:user, name: "Marc Roux"),
                             visitor_type: VisitorType.find_by!(key: "visitor"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Claire", last_name: "Exemple", email: "claire@exemple.ch"))
      visitor = create(:visitor, first_name: "Paul", last_name: "Exemplaire", email: "paul@exemple.ch")
      present = create(:visit, site: site, status: "arrived", visitor_type: VisitorType.find_by!(key: "visitor"))
      create(:visit_visitor, visit: present, visitor: visitor, status: "arrived")
      create(:check_in, visit: present, visitor: visitor, site: site)
    end
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def open_kiosk(width, height)
    with_page do |pw|
      pw.set_viewport_size(width: width, height: height)
      pw.add_init_script(script: fake_visual_viewport)
    end
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css("[data-testid='action-choice']")
    expect(page).to have_no_css("body > .flash", wait: 12)
  end

  # Le clavier s'ouvre (fenêtre visible réduite) pendant la saisie, comme sur iPadOS.
  def type_with_keyboard(field, text, visible_height)
    find_field(field).click
    page.execute_script("window.__keyboardViewport = arguments[0]; window.visualViewport.dispatchEvent(new Event('resize'));", visible_height)
    fill_in field, with: text
  end

  def hidden_by_keyboard(selectors, visible_height)
    page.evaluate_script(<<~JS)
      (() => #{selectors.to_json}.flatMap((s) => { const el = document.querySelector(s); if (!el) return [`${s} absent`];
        const b = el.getBoundingClientRect();
        return (b.top < 0 || b.bottom > #{visible_height} + 0.5) ? [`${s} ${Math.round(b.top)}→${Math.round(b.bottom)} / ${#{visible_height}}`] : []; }))()
    JS
  end

  def shot(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
    with_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/clavier-#{name}.png").to_s, scale: "css") }
  end

  { [ 1024, 768, 420, :ipad_landscape ] => "paysage", [ 768, 1024, 690, :ipad_portrait ] => "portrait" }.each do |(width, height, visible, driver), orientation|
    # V2-3 : le rendez-vous et le départ se retrouvent par l'adresse e-mail ; le champ et son bouton « Valider » restent
    # au-dessus du clavier (plus de liste de noms).
    it "#{orientation} #{width}×#{height}, clavier ouvert (#{visible} px visibles) : champ et bouton ou 1re ligne visibles (rendez-vous, hôte, départ)" do
      driven_by driver
      open_kiosk(width, height)
      hidden = []

      click_button "J'ai un rendez-vous"
      type_with_keyboard("appointment-email", "claire@exemple.ch", visible)
      expect(page).to have_button("Valider", disabled: false)
      shot("#{width}x#{height}-attendu")
      hidden += hidden_by_keyboard([ "#appointment-email", "[data-testid='email-form'] .kiosk-choice" ], visible)

      visit "/kiosk"
      click_button "Je n'ai pas de rendez-vous"
      click_button "Visiteur"
      fill_in "Prénom", with: "Lise"
      fill_in "Nom", with: "Meitner"
      click_button "Continuer"
      type_with_keyboard("host-query", "Fav", visible)
      expect(page).to have_button("David Favre")
      shot("#{width}x#{height}-hote")
      hidden += hidden_by_keyboard([ "#host-query", "[data-testid='kiosk-screen'] .kiosk-results li:first-child .kiosk-choice" ], visible)

      visit "/kiosk"
      click_button "Je quitte le bâtiment"
      type_with_keyboard("departure-email", "paul@exemple.ch", visible)
      expect(page).to have_button("Valider", disabled: false)
      shot("#{width}x#{height}-depart")
      hidden += hidden_by_keyboard([ "#departure-email", "[data-testid='email-form'] .kiosk-choice" ], visible)

      expect(hidden).to eq([])
    end
  end
end
