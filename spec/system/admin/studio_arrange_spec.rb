# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (point 17, CDC E2 glisser-déposer, E3 tablette = simulation après Publier, P5 garde-fous),
# WCAG 2.1.1 et 2.5.7 (alternative au glisser : ↑ / ↓ au clavier), CDC §7.5 (cibles ≥ 44 px).
RSpec.describe "Studio : glisser-déposer des blocs de l'accueil (point 17)", :roles, type: :system do
  it_behaves_like "glisser-déposer des blocs sur la tablette simulée", "souris"
  it_behaves_like "garde-fous mesurés, tablette simulée hors de la vue"

  describe "alternative au clavier et garde-fous impossibles à casser" do
    include StudioArrange

    let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
    let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
    let(:site_tenant) { site.site_tenant_for(acme) }

    before do
      map_groups!(acme)
      with_tenant(acme) do
        VisitorType.install_defaults!
        KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = KioskLayoutDocument.from_theme(site_tenant) }.save!
      end
      page.current_window.resize_to(1440, 1000)
    end

    it "↓ au clavier déplace la langue dans la zone principale, annoncé, et la tablette simulée suit" do
      open_appearance_arrange
      find("[data-testid='block-down-language']").send_keys(:enter)
      expect(page).to have_css("[data-testid='arrange-status']", text: "« Langue » déplacé : Zone principale, place 1.", visible: :all)
      expect(twin_zone_ids_eventually("main", %w[language actions])).to eq(%w[language actions])
      expect(page).to have_css("[data-zone-list='main'] [data-block-row='language']")
    end

    # Revue ar-M1 : la garde est FORCÉE. Une règle ajoutée par le CSSOM de la tablette simulée (jamais un style en ligne)
    # pousse les boutons d'arrivée sous le bord dès qu'ils sont dans le pied : le déplacement ↓ est accepté par le
    # serveur et par move.ts (pied 2/3), seule la mesure du rendu le refuse.
    it "un déplacement qui pousse les boutons d'arrivée hors de l'écran est annulé : message, brouillon intact, rien d'enregistré" do
      open_appearance_arrange
      within_frame(twin_frame) do
        page.execute_script(<<~JS)
          const sheet = [...document.styleSheets].find((s) => { try { return s.cssRules.length >= 0; } catch { return false; } });
          sheet.insertRule("body.kiosk .kiosk-screen--layout [data-zone='footer'] > [data-block='actions'] { position: relative; top: 2000px; }", sheet.cssRules.length);
        JS
      end
      expect(page).to have_button("Enregistrer", disabled: true)
      count_patches
      find("[data-testid='block-down-actions']").click
      expect(page).to have_css("[data-testid='arrange-status']",
                               text: "Déplacement de « Boutons d'arrivée et de départ » annulé : un élément obligatoire serait sorti de l'écran ou deviendrait trop petit.",
                               visible: :all, wait: 5)
      expect([ twin_zone_ids_eventually("main", %w[actions]), twin_zone_ids("footer") ]).to eq([ %w[actions], %w[site_name privacy] ])
      expect(page).to have_css("[data-zone-list='main'] [data-block-row='actions']")
      expect(page).to have_button("Enregistrer", disabled: true) # brouillon rendu tel qu'avant, rien de « modifié »
      expect(patches).to eq(0) # revue ar-m5 : aucune écriture autour du déplacement annulé
      expect(required_problems).to eq([])
      with_tenant(acme) { expect(KioskLayout.draft_for(site_tenant).document.dig("orientations", "landscape", "zones", "main")).to eq(%w[actions]) }
    end

    # Revue ar-m4 (tranché par Axionyx 06h30) : la tablette simulée ne renvoie plus aucun rapport mesuré (images
    # d'animation coupées dans le cadre) : pendant l'attente, Enregistrer est inactif et rien n'atteint la base ; sans
    # rapport conforme sous 2 s, le déplacement est annulé avec le même message.
    # Les rapports « guards » de la tablette simulée ne sont plus envoyés au Studio (parent.postMessage filtré) : la
    # tablette mesure aussi sans image depuis l'écart WebKit de la démo e33b6b0e, couper ses images ne suffit plus.
    def silence_twin_reports
      page.execute_script(<<~JS)
        const send = window.postMessage.bind(window);
        window.postMessage = (data, ...rest) => (data && data.type === "guards" ? undefined : send(data, ...rest));
      JS
    end

    # Revue ar-m5 : requêtes PATCH du Studio comptées (fetch du back-office), pour prouver qu'aucune écriture ne part.
    def count_patches
      page.execute_script(<<~JS)
        window.__patches = 0; const original = window.fetch;
        window.fetch = (url, init) => { if (String(init?.method || "GET").toUpperCase() === "PATCH") window.__patches += 1; return original(url, init); };
      JS
    end

    def patches = page.evaluate_script("window.__patches")

    it "pendant que le déplacement attend son jugement, Enregistrer est inactif : un clic n'écrit rien" do
      open_appearance_arrange
      silence_twin_reports
      find("[data-testid='block-down-language']").click
      expect(page).to have_css("[data-testid='arrange-status']", text: "« Langue » déplacé", visible: :all)
      count_patches
      expect(page).to have_button("Enregistrer", disabled: true)
      # Le bouton reçoit quand même le clic (évènement envoyé au bouton, comme un double appui) : save() se refuse aussi.
      page.execute_script("document.querySelector('[data-testid=appearance-save]').dispatchEvent(new MouseEvent('click', { bubbles: true }))")
      sleep 0.3
      expect(patches).to eq(0)
      with_tenant(acme) { expect(KioskLayout.draft_for(site_tenant).document.dig("orientations", "landscape", "zones", "main")).to eq(%w[actions]) }
    end

    # Revue kl-m3 : save() lui-même se refuse, pas seulement le bouton : l'attribut disabled retiré à la main, le clic
    # atteint le gestionnaire de Vue (save), qui ne doit rien envoyer tant que le déplacement n'est pas jugé.
    it "pendant l'attente du jugement, save() appelé malgré tout (bouton réactivé à la main) n'envoie aucun PATCH" do
      open_appearance_arrange
      silence_twin_reports
      find("[data-testid='block-down-language']").click
      expect(page).to have_button("Enregistrer", disabled: true)
      count_patches
      page.execute_script("const b = document.querySelector('[data-testid=appearance-save]'); b.disabled = false; b.click();")
      sleep 0.3
      expect(patches).to eq(0)
    end

    # Revue kl-m1 : un second déplacement pendant l'attente est refusé ET annoncé (zone aria-live), le bloc ne bouge pas.
    it "un déplacement demandé pendant l'attente du jugement est annoncé « en cours de vérification » et refusé" do
      open_appearance_arrange
      silence_twin_reports
      find("[data-testid='block-down-language']").click
      expect(page).to have_css("[data-testid='arrange-status']", text: "« Langue » déplacé", visible: :all)
      find("[data-testid='block-up-title']").click
      expect(page).to have_css("[data-testid='arrange-status']",
                               text: "Déplacement en cours de vérification : « Titre » n'a pas bougé", visible: :all)
      expect(all("[data-zone-list='aside'] [data-block-row]").map { |row| row["data-block-row"] }).to eq(%w[logo title])
    end

    it "aucun rapport mesuré conforme sous 2 s : le déplacement est annulé (message du délai, brouillon intact, rien en base)" do
      open_appearance_arrange
      count_patches
      silence_twin_reports
      find("[data-testid='block-down-language']").click
      expect(page).to have_css("[data-testid='arrange-status']", text: "« Langue » déplacé", visible: :all)
      # Délai dépassé : son propre message, jamais celui d'un élément obligatoire (écart de la démo e33b6b0e).
      expect(page).to have_css("[data-testid='arrange-status']",
                               text: "Déplacement de « Langue » annulé : la tablette simulée n'a pas pu le vérifier à temps. Réessayez.",
                               visible: :all, wait: 4)
      expect(patches).to eq(0)
      expect(page).to have_css("[data-zone-list='aside'] [data-block-row='language']")
      expect(page).to have_button("Enregistrer", disabled: true)
      with_tenant(acme) { expect(KioskLayout.draft_for(site_tenant).document.dig("orientations", "landscape", "zones", "aside")).to eq(%w[logo title language]) }
    end

    # Revue ar-m2 : robot CSP pendant un glisser (souris et doigt) : aucune violation dans le Studio ni dans la tablette
    # simulée ; témoin : un attribut style posé exprès dans la tablette EST relevé (le collecteur y écoute bien).
    it "glisser à la souris puis au doigt : aucune violation CSP, page et tablette simulée" do
      collector = <<~JS
        window.__csp = [];
        document.addEventListener('securitypolicyviolation', (e) => window.__csp.push(`${e.violatedDirective} ${e.blockedURI || 'inline'}`));
      JS
      page.driver.with_playwright_page { |pw| pw.context.add_init_script(script: collector) }
      open_appearance_arrange
      mouse_drag("[data-block-id='language']", "[data-block-id='actions']", to: { dy: 0.0, offset_y: -6 })
      expect(twin_zone_ids_eventually("main", %w[language actions])).to eq(%w[language actions])
      touch_drag("[data-block-id='logo']", "[data-block-id='privacy']", to_dy: 0.5, to_offset_y: 0)
      footer = twin_zone_ids("footer")
      15.times { break if footer.include?("logo"); sleep 0.2; footer = twin_zone_ids("footer") }
      expect(footer).to include("logo")
      sleep 0.5
      expect(page.evaluate_script("window.__csp")).to eq([])
      within_frame(twin_frame) do
        expect(page.evaluate_script("window.__csp")).to eq([])
        page.execute_script("document.body.setAttribute('style', 'outline: 1px solid red')")
        sleep 0.3
        expect(page.evaluate_script("window.__csp").join).to include("style-src")
      end
    end

    # Revue de code gb-m1 : pendant un glisser qui reste sur la même zone, la zone éclairée n'est plus réécrite à chaque
    # mouvement (classList.add relançait l'ajustement de KioskFrame à chaque image).
    it "glisser qui reste sur la même zone : la classe de la zone n'est écrite qu'une fois" do
      open_appearance_arrange
      within_frame(twin_frame) do
        count = page.evaluate_script(<<~JS)
          (() => { const d = document; let writes = 0;
            new MutationObserver((records) => { writes += records.filter((r) => r.target.matches('[data-zone]')).length; }).observe(d.querySelector('.kiosk-screen--layout'),
              { subtree: true, attributes: true, attributeFilter: ['class'] });
            const zoneWrites = () => writes;
            const src = d.querySelector("[data-block-id='language']").getBoundingClientRect();
            const dst = d.querySelector("[data-block-id='actions']").getBoundingClientRect();
            const fire = (type, x, y, target) => (target || d.elementFromPoint(x, y)).dispatchEvent(new PointerEvent(type,
              { bubbles: true, cancelable: true, composed: true, pointerId: 9, pointerType: 'mouse', isPrimary: true,
                clientX: x, clientY: y, buttons: type === 'pointerup' ? 0 : 1 }));
            const ax = src.left + src.width / 2, ay = src.top + src.height / 2;
            const start = d.elementFromPoint(ax, ay); fire('pointerdown', ax, ay, start);
            const bx = dst.left + dst.width / 2, by = dst.top + dst.height / 2;
            for (let i = 1; i <= 8; i++) fire('pointermove', ax + (bx - ax) * i / 8, ay + (by - ay) * i / 8, start);
            return new Promise((done) => setTimeout(() => {
              const arrived = zoneWrites();
              for (let i = 0; i < 20; i++) fire('pointermove', bx + (i % 5) * 3, by + (i % 3) * 3, start);
              setTimeout(() => { const jitter = zoneWrites() - arrived; fire('pointercancel', bx, by, start); done(jitter); }, 50);
            }, 50)); })()
        JS
        expect(count).to eq(0)
      end
    end

    # r1 (geste du 08/12 06h41) : le focus clavier suit le bloc quand il change de zone.
    it "au clavier, le bloc qui change de zone garde le focus (↓ puis ↑), et chaque déplacement est annoncé" do
      open_appearance_arrange
      button = find("[data-testid='block-down-language']")
      button.send_keys(:enter)
      expect(page).to have_css("[data-testid='arrange-status']", text: "« Langue » déplacé : Zone principale, place 1.", visible: :all)
      expect(page).to have_css("[data-zone-list='main'] [data-testid='block-down-language']:focus")
      sleep 0.3 # jugement de la tablette (deux images)
      page.send_keys(:enter) # toujours sur ↓ de la langue, sans tabulation : sous les boutons, même zone
      expect(page).to have_css("[data-testid='arrange-status']", text: "« Langue » déplacé : Zone principale, place 2.", visible: :all)
      expect(page).to have_css("[data-zone-list='main'] [data-testid='block-down-language']:focus")
      sleep 0.3
      page.send_keys(:enter) # bout de la zone : pied
      expect(page).to have_css("[data-testid='arrange-status']", text: "« Langue » déplacé : Pied de page, place 1.", visible: :all)
      expect(page).to have_css("[data-zone-list='footer'] [data-testid='block-down-language']:focus")
      sleep 0.3
      page.send_keys(:shift, :tab) # ↑ du même bloc
      page.send_keys(:enter)
      expect(page).to have_css("[data-testid='arrange-status']", text: "« Langue » déplacé : Zone principale, place 2.", visible: :all)
      expect(page).to have_css("[data-zone-list='main'] [data-testid='block-up-language']:focus")
    end

    # r2 : boutons d'arrivée dans le pied = avertissement, jamais un refus.
    it "boutons d'arrivée déplacés dans le pied : avertissement des deux tiers vides, l'enregistrement reste possible" do
      open_appearance_arrange
      expect(page).to have_no_css("[data-testid='footer-actions-warning']")
      find("[data-testid='block-down-actions']").click
      expect(page).to have_css("[data-testid='footer-actions-warning']", text: "les deux tiers droits restent vides")
      expect(page).to have_button("Enregistrer", disabled: false, wait: 3)
      click_button "Enregistrer"
      expect(page).to have_css("[data-testid='appearance-tab'] [role='status']", text: "Brouillon enregistré")
      with_tenant(acme) { expect(KioskLayout.draft_for(site_tenant).document.dig("orientations", "landscape", "zones", "footer")).to include("actions") }
    end

    it "chaque bloc, descendu puis remonté jusqu'au bout au clavier : les obligatoires restent toujours dans l'écran, ≥ 44 px" do
      open_appearance_arrange
      %w[logo title language actions site_name privacy].each do |id|
        [ "down", "up" ].each do |direction|
          8.times do
            button = find("[data-testid='block-#{direction}-#{id}']")
            before = page.evaluate_script("document.querySelector('[data-testid=arrange-status]').textContent")
            button.click
            sleep 0.15
            break if page.evaluate_script("document.querySelector('[data-testid=arrange-status]').textContent") == before

            sleep 0.4 # mesure de la tablette (deux images), puis annulation éventuelle
            expect(required_problems).to eq([]), "#{id} #{direction} : #{required_problems.inspect}"
          end
        end
      end
    end
  end
end
