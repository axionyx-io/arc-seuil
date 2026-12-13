# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-01, KIO-03, KIO-14, OPT-02, CDC §7.5. Relecture du PDF du 28/11 (lignes 1.1, 3.4, 3.14, lot C) :
# sur un iPad en PAYSAGE (1024×768, bandeau de démonstration de 32 px compris), l'en-tête aux couleurs de l'entité et un
# titre sur deux lignes prenaient ~60 % de la hauteur : seuls 3 des 5 boutons de l'accueil étaient visibles, la ligne de
# résultat de la recherche par nom était sous la ligne de flottaison et le bouton « J'ai lu et j'accepte » coupé. Tout
# l'accueil, la 1re ligne de résultat et le bouton du règlement se voient SANS défiler, en paysage comme en portrait
# (768×1024) et au téléphone (390×844). Décision d'Axionyx du 28/11 10h24 (brief, point 20 : iPad 1024×768 ET 768×1024) : en
# PORTRAIT aussi, l'accueil, la 1re ligne de résultat et « J'ai lu et j'accepte » sont visibles sans défiler (KIO-06),
# chaque orientation avec son pilote iPad (:ipad_landscape, :ipad_portrait).
RSpec.describe "Kiosque : tenir dans la fenêtre sans défiler", :roles, type: :system do
  describe "l'essentiel de chaque écran tient sans défiler (iPad paysage)" do
    let(:acme) { create(:tenant, :acme) }
    let(:site) { create(:site, name: "Siège — Exemple", tenants: [ acme ]) }
    let(:welcome) { "Bienvenue chez Acme SA — la fabrique d'ébauches au service des marques horlogères" }

    before do
      allow(Seuil::Demo).to receive(:enabled?).and_return(true)
      link = site.site_tenant_for(acme)
      link.update_settings!("employee_presence" => true, texts: { "welcome" => { "fr" => welcome, "en" => welcome, "de" => welcome } })
      link.logo.attach(io: StringIO.new(%(<svg xmlns="http://www.w3.org/2000/svg" width="300" height="100" viewBox="0 0 300 100"><rect width="300" height="100"/></svg>)),
                       filename: "logo.svg", content_type: "image/svg+xml")
      with_tenant(acme) do
        VisitorType.install_defaults!
        create(:policy, kind: "safety", version: 1, active: true, validity_days: 365,
                        title_i18n: { "fr" => "Confidentialité", "de" => "Vertraulichkeit", "en" => "Confidentiality" },
                        body_i18n: { "fr" => "Texte long. " * 200, "de" => "Langer Text. " * 200, "en" => "Long text. " * 200 })
        visit = create(:visit, site: site, scheduled_at: Time.current, host_user: create(:user, name: "Marc Roux"),
                               visitor_type: VisitorType.find_by!(key: "visitor"))
        create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Claire", last_name: "Exemple", email: "claire@exemple.ch"))
      end
    end

    def resize(width, height) = page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: width, height: height) }

    # Éléments hors de la fenêtre (au-dessus, au-dessous ou de côté), sans défiler la page.
    def outside(selector)
      page.evaluate_script(<<~JS)
        (() => { window.scrollTo(0, 0);
          return Array.from(document.querySelectorAll(#{selector.to_json})).filter((el) => el.getBoundingClientRect().width)
            .map((el) => { const b = el.getBoundingClientRect();
              return (b.top < 0 || b.left < 0 || b.bottom > window.innerHeight + 0.5 || b.right > window.innerWidth + 0.5)
                ? `${el.textContent.trim().slice(0, 40)} ${Math.round(b.top)}→${Math.round(b.bottom)} / ${window.innerHeight}` : null; })
            .filter(Boolean); })()
      JS
    end

    # Capture à l'échelle CSS (tmp/recette/captures), pour juger l'écran à l'œil.
    def shot(name)
      FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
      page.driver.with_playwright_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/paysage-#{name}.png").to_s, scale: "css") }
    end

    def open_welcome
      activate_kiosk(create(:kiosk, site: site))
      expect(page).to have_css("[data-testid='action-choice']")
      expect(page).to have_css(".seuil-demo-banner")
      expect(page).to have_no_css("body > .flash", wait: 12) # message d'activation retiré (8 s), comme devant le visiteur
    end

    # Paysage et portrait : tout (accueil, 1re ligne de résultat, bouton du règlement) ;
    # téléphone : rien ne déborde de côté (l'écran défile en hauteur, comme avant).
    { [ 1024, 768, :ipad_landscape ] => %i[welcome result sign], [ 768, 1024, :ipad_portrait ] => %i[welcome result sign],
      [ 390, 844, :ipad_portrait ] => %i[sideways] }.each do |(width, height, driver), checks|
      it "#{width}×#{height} (#{driver}) : #{checks.join(', ')} visibles sans défiler" do
        driven_by driver
        resize(width, height)
        open_welcome
        expect(page).to have_css(".kiosk-choices .kiosk-choice", count: 5)
        shot("#{width}x#{height}-accueil")
        expect(outside(".kiosk-choices .kiosk-choice")).to eq([]) if checks.include?(:welcome)
        expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= width

        click_button "J'ai un rendez-vous"
        identify_by_email("claire@exemple.ch") # V2-3 : e-mail, plus le nom
        expect(page).to have_css("[data-testid='identity-confirm']", text: "Claire E. ?")
        shot("#{width}x#{height}-recherche")
        expect(outside("[data-testid='identity-confirm'] .kiosk-choice")).to eq([]) if checks.include?(:result)
        expect(page.evaluate_script("document.documentElement.scrollWidth")).to be <= width

        click_button "C'est bien moi"
        expect(page).to have_css("[data-testid='sign']")
        shot("#{width}x#{height}-reglement")
        expect(outside("[data-testid='sign']")).to eq([]) if checks.include?(:sign)
      end
    end

    it "en anglais aussi (titres plus longs), en paysage : tout l'accueil est visible" do
      driven_by :ipad_landscape
      open_welcome
      click_button "English"
      expect(page).to have_css("[data-testid='action-choice']", text: "What would you like to do?")
      shot("1024x768-accueil-en")
      expect(outside(".kiosk-choices .kiosk-choice")).to eq([])
      expect(outside("[data-testid='welcome']")).to eq([])
    end
  end

  # (ordre d'Axionyx du 28/11, lot C) : en PORTRAIT 768×1024, bandeau de démonstration de 32 px compris, le
  # nom du site en pied de l'écran du règlement passait sous la ligne de flottaison. CHAQUE écran du parcours (accueil,
  # choix de l'entité, téléphone, recherche, type, identité, hôte, formulaire, règlement et signature, tâches, consignes,
  # photo, Wi-Fi et récapitulatif, départ, au revoir, employé) tient ENTIER dans la fenêtre, en portrait 768×1024 et en
  # paysage 1024×768 : la page ne défile pas, titre, contrôles et pied de page (nom du site) sont dans la fenêtre, la carte
  # ne cache rien ; seul le texte du règlement, naturellement long, défile DANS sa zone.
  # Exigences couvertes : KIO-01, KIO-03, KIO-04, KIO-05, KIO-06, KIO-07, KIO-11, KIO-12, KIO-14, OPT-02, CDC §7.5.
  describe "chaque écran du parcours tient entier dans la fenêtre (iPad portrait et paysage)" do
    let(:acme) { create(:tenant, :acme) }
    let(:globex) { create(:tenant, :globex) }
    let(:site) { create(:site, name: "Siège — Exemple", tenants: [ acme, globex ]) }
    let(:welcome) { "Bienvenue chez Acme SA — la fabrique d'ébauches au service des marques horlogères" }
    let(:problems) { [] }

    before do
      allow(Seuil::Demo).to receive(:enabled?).and_return(true)
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
      map_groups!(acme)
      acme.update!(photo_enabled: true)
      link = site.site_tenant_for(acme)
      link.update!(settings: link.site_settings.merge(wifi_enabled: true).to_h, wifi_ssid: "Acme-Guest",
                   wifi_passphrase: "Phrase-du-Jour-2026", wifi_passphrase_updated_at: Time.current)
      link.update_settings!("employee_presence" => true, texts: { "welcome" => { "fr" => welcome, "en" => welcome, "de" => welcome } })
      link.logo.attach(io: StringIO.new(%(<svg xmlns="http://www.w3.org/2000/svg" width="300" height="100" viewBox="0 0 300 100"><rect width="300" height="100"/></svg>)),
                       filename: "logo.svg", content_type: "image/svg+xml")
      with_tenant(acme) do
        VisitorType.install_defaults!
        create(:policy, kind: "safety", version: 1, active: true, validity_days: 365,
                        title_i18n: { "fr" => "Confidentialité", "de" => "Vertraulichkeit", "en" => "Confidentiality" },
                        body_i18n: { "fr" => "Texte long. " * 200, "de" => "Langer Text. " * 200, "en" => "Long text. " * 200 })
        type = VisitorType.find_by!(key: "contractor")
        create(:form_field, visitor_type: type, key: "vehicule", kind: "text",
                            label_i18n: { "fr" => "Plaque du véhicule", "de" => "Kennzeichen", "en" => "Licence plate" })
        type.reload.update!(flow: %w[identity host form policy tasks safety photo summary],
                            safety_text_i18n: { "fr" => "Gilet orange sur le quai.", "de" => "Orange Weste an der Rampe.", "en" => "Orange vest on the dock." })
        visit = create(:visit, site: site, scheduled_at: Time.current, host_user: create(:user, name: "Marc Roux"),
                               visitor_type: VisitorType.find_by!(key: "visitor"))
        create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Claire", last_name: "Exemple", email: "claire@exemple.ch"))
      end
    end

    attr_accessor :prefix

    def with_page(&) = page.driver.with_playwright_page(&)

    # Ce qui ne tient pas dans la fenêtre, sans défiler : défilement de la page (hauteur ou largeur), carte qui cache une
    # partie de son contenu, titre, contrôle ou pied de page (nom du site) hors de la fenêtre. Le texte du règlement
    # (.policy-scroll) est la seule zone qui défile, et seulement en elle-même.
    def overflow
      page.evaluate_script(<<~JS)
        (() => { window.scrollTo(0, 0);
          const issues = [], root = document.documentElement, H = window.innerHeight, W = window.innerWidth;
          if (root.scrollHeight > H + 1) issues.push(`la page défile : ${root.scrollHeight} px pour ${H}`);
          if (root.scrollWidth > W + 1) issues.push(`défilement horizontal : ${root.scrollWidth} px pour ${W}`);
          document.querySelectorAll('[data-testid=kiosk-screen] *').forEach((el) => {
            if (el.matches('.policy-scroll')) return;
            const s = getComputedStyle(el);
            if (/(auto|scroll|hidden)/.test(s.overflowY) && el.scrollHeight > el.clientHeight + 1 && el.clientHeight > 0)
              issues.push(`zone coupée ${el.className || el.tagName} : ${el.scrollHeight} px pour ${el.clientHeight}`);
          });
          const shown = '[data-testid=kiosk-screen] :is(h1, h2, button, input, select, a, label, video, img, canvas, .kiosk-site, .kiosk-lead, .kiosk-qr, .policy-scroll, [data-testid=safety-text])';
          document.querySelectorAll(shown).forEach((el) => {
            const b = el.getBoundingClientRect();
            if (!b.width || !b.height || getComputedStyle(el).visibility === 'hidden') return;
            if (b.top < -0.5 || b.left < -0.5 || b.bottom > H + 0.5 || b.right > W + 0.5)
              issues.push(`hors fenêtre « ${(el.textContent || el.getAttribute('alt') || el.tagName).trim().slice(0, 30)} » ${Math.round(b.top)}→${Math.round(b.bottom)} / ${H}`);
          });
          return issues; })()
      JS
    end

    def fits!(name)
      FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures"))
      with_page { |pw| pw.screenshot(path: Rails.root.join("tmp/recette/captures/tient-#{prefix}-#{name}.png").to_s, scale: "css", animations: "disabled") }
      expect(page).to have_css(".kiosk-site", text: "Siège — Exemple")
      problems << "#{name} : #{overflow.join("\n    ")}" if overflow.any?
    end

    def resize(width, height) = with_page { |pw| pw.set_viewport_size(width: width, height: height) }

    def open_acme
      expect(page).to have_css("[data-testid='entity-choice']")
      click_button "Acme SA"
      expect(page).to have_css("[data-testid='action-choice']")
      # Logo chargé avec le thème de l'entité : mesuré avec lui (sans, l'accueil paraissait tenir à tort).
      expect(page).to have_css("img[data-testid='logo']")
      page.evaluate_async_script("const img = document.querySelector('[data-testid=logo]'); img.complete ? arguments[0]() : img.onload = arguments[0];")
    end

    def welcome_screens!
      activate_kiosk(create(:kiosk, site: site))
      expect(page).to have_css(".seuil-demo-banner")
      expect(page).to have_no_css("body > .flash", wait: 12)
      expect(page).to have_css("[data-testid='entity-choice']")
      fits!("01-entite")
      open_acme
      fits!("02-accueil")
      click_button "Continuer sur mon téléphone"
      expect(page).to have_css("[data-testid='remote-qr']")
      fits!("02b-telephone")
      find("[data-testid='remote-qr'] button", match: :first).click
      expect(page).to have_no_css("[data-testid='remote-qr']")
    end

    def expected_screens!
      # Visiteur attendu : QR ou e-mail (V2-3), salutation (V2-4), règlement long et signature, récapitulatif.
      click_button "J'ai un rendez-vous"
      expect(page).to have_css("[data-testid='qr-scanner']")
      fits!("03-attendu")
      identify_by_email("claire@exemple.ch")
      expect(page).to have_css("[data-testid='identity-confirm']", text: "Claire E. ?")
      fits!("04-recherche")
      click_button "C'est bien moi"
      expect(page).to have_css("[data-testid='sign']")
      fits!("05-reglement")
      expect(page.evaluate_script("(() => { const el = document.querySelector('.policy-scroll'); return el.scrollHeight > el.clientHeight; })()"))
        .to be(true) # le texte long défile dans sa zone
      read_policy_to_end
      sign_on_pad
      expect(page).to have_button("J'ai lu et j'accepte", disabled: false)
      fits!("06-signature")
      click_button "J'ai lu et j'accepte"
      expect(page).to have_css("[data-testid='summary']")
      fits!("07-confirmation")
      find("button", text: /Terminer/).click
    end

    def contractor_screens!
      # Intervenant sans adresse : type, identité, hôte, formulaire, règlement, tâches, consignes, photo, Wi-Fi à l'écran.
      open_acme
      click_button "Je n'ai pas de rendez-vous"
      expect(page).to have_button("Intervenant")
      fits!("08-type")
      click_button "Intervenant"
      fill_in "Prénom", with: "Léa"
      fill_in "Nom", with: "Monteuse"
      fits!("09-identite")
      click_button "Continuer"
      fill_in "host-query", with: "Fav"
      expect(page).to have_button("David Favre")
      fits!("10-hote")
      click_button "David Favre"
      fill_in "Plaque du véhicule", with: "VD 123 456"
      fits!("11-formulaire")
      click_button "Continuer"
      expect(page).to have_css("[data-testid='sign']")
      read_policy_to_end
      sign_on_pad
      click_button "J'ai lu et j'accepte"
      expect(page).to have_css("[data-testid='tasks']")
      fits!("12-taches")
      all("[data-testid=tasks] label").each(&:click)
      click_button "Je confirme"
      expect(page).to have_css("[data-testid='safety-text']", text: "Gilet orange sur le quai.")
      fits!("13-consignes")
      click_button "J'ai pris connaissance des consignes"
      find("[data-testid=photo-consent]").click
      expect(page).to have_button("Prendre la photo", disabled: false)
      fits!("14-photo")
      click_button "Prendre la photo"
      expect(page).to have_css("[data-testid='photo-confirm']")
      fits!("15-photo-prise")
      find("[data-testid=photo-confirm]").click
      expect(page).to have_css("[data-testid='summary']")
      with_tenant(acme) { WifiCredentialJob.perform_now(CheckIn.order(:created_at).last) }
      expect(page).to have_css("[data-testid='wifi-screen']")
      fits!("16-wifi")
      find("button", text: /Terminer/).click
    end

    def departure_screens!
      # Départ par l'e-mail (V2-3), salutation (V2-4), puis au revoir (V2-1 : plus de pointage d'employé au kiosque).
      open_acme
      click_button "Je quitte le bâtiment"
      expect(page).to have_css("#departure-email")
      fits!("17-depart")
      identify_by_email("claire@exemple.ch", field: "departure-email")
      expect(page).to have_css("[data-testid='departure-confirm']", text: "Claire E. ?")
      fits!("18-depart-confirmer")
      click_button "Confirmer mon départ"
      expect(page).to have_css("[data-testid='goodbye']")
      fits!("19-au-revoir")
    end

    { [ 768, 1024, :ipad_portrait_camera ] => "portrait", [ 1024, 768, :ipad_landscape_camera ] => "paysage" }.each do |(width, height, driver), orientation|
      it "#{orientation} #{width}×#{height} : de l'accueil au départ, chaque écran tient sans défiler, pied de page compris" do
        driven_by driver
        resize(width, height)
        self.prefix = "#{width}x#{height}"
        welcome_screens!
        expected_screens!
        contractor_screens!
        departure_screens!
        expect(problems).to be_empty, "\n#{problems.join("\n")}"
      end
    end
  end
end
