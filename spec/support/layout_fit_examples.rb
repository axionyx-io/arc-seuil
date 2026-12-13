# frozen_string_literal: true

# Point 17 (geste final du 08/12) : l'accueil en gabarit tient dans l'écran, tous gabarits, 1 à 6 boutons. Exemples
# partagés par Chromium (spec/system/kiosk/layout_fit_spec.rb) et Safari (spec/system/webkit/layout_fit_webkit_spec.rb).
RSpec.shared_examples "accueil en gabarit qui tient dans l'écran" do |engine|
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let(:globex) { create(:tenant, :globex) }
  let!(:site) { create(:site, name: "Siège — Exemple", tenants: [ acme, globex ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:welcome) { "Bienvenue chez Acme SA — la fabrique d'ébauches au service des marques horlogères" }

  before do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true) # bandeau de démonstration : 32 px de moins, comme la démo
    site.site_tenants.each { |link| link.update_settings!(shared_registry: true) }
    site_tenant.update_settings!(texts: { "welcome" => { "fr" => welcome } })
    site_tenant.logo.attach(io: StringIO.new(%(<svg xmlns="http://www.w3.org/2000/svg" width="300" height="100" viewBox="0 0 300 100"><rect width="300" height="100" fill="#fff"/></svg>)),
                            filename: "logo.svg", content_type: "image/svg+xml")
    [ acme, globex ].each { |tenant| with_tenant(tenant) { VisitorType.install_defaults! } }
  end

  def publish_template(template)
    with_tenant(acme) do
      document = KioskLayoutDocument.from_theme(site_tenant).deep_dup
      document["orientations"].each_value { |layout| layout["template"] = template }
      KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = document }.save!
      KioskPublication.publish!(site_tenant.reload, author: nil)
    end
  end

  # Contrôles de l'écran mal placés : hors de la fenêtre, sous le pied, recouverts (le point central n'atteint pas le
  # contrôle) ou trop petits ; et défilement de la page.
  def misplaced
    page.evaluate_script(<<~JS)
      (() => {
        window.scrollTo(0, 0);
        const foot = document.querySelector('[data-zone=footer]');
        const f = foot ? foot.getBoundingClientRect() : null;
        const bad = [];
        document.querySelectorAll('.kiosk-screen :is(button, a)').forEach((el) => {
          const b = el.getBoundingClientRect();
          if (!b.width || !b.height) return;
          const name = el.textContent.trim().slice(0, 32);
          if (b.top < 0 || b.left < 0 || b.bottom > window.innerHeight + 0.5 || b.right > window.innerWidth + 0.5)
            return bad.push(`${name} hors écran ${Math.round(b.top)}→${Math.round(b.bottom)}/${window.innerHeight}`);
          if (f && !foot.contains(el) && b.bottom > f.top + 0.5 && b.top < f.bottom && b.right > f.left && b.left < f.right)
            return bad.push(`${name} sous le pied ${Math.round(b.bottom)}>${Math.round(f.top)}`);
          const hit = document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2);
          // Mise en page du Studio (point 17, body.kiosk--arranging) : le bloc entier se saisit, ses boutons ne reçoivent
          // plus le pointeur ; le point central doit alors atteindre le bloc du contrôle (jamais un autre bloc ni le pied).
          const own = document.body.classList.contains("kiosk--arranging") ? el.closest("[data-block-id]") : null;
          if (!hit || !(el === hit || el.contains(hit) || (own && own === hit))) return bad.push(`${name} recouvert`);
          if (b.height < 44 || b.width < 44) bad.push(`${name} ${Math.round(b.width)}×${Math.round(b.height)} < 44`);
        });
        const doc = document.scrollingElement || document.documentElement;
        if (doc.scrollHeight > window.innerHeight + 1) bad.push(`page qui défile ${doc.scrollHeight - window.innerHeight} px`);
        return bad;
      })()
    JS
  end

  # Le resserrement suit le changement de contenu à l'image suivante (KioskFrame, requestAnimationFrame) : relu jusqu'à 1 s.
  def settled_misplaced
    result = misplaced
    10.times { break if result.empty?; sleep 0.1; result = misplaced }
    result
  end

  # Carte ramenée à n choix (copies du 1er pour en ajouter, choix masqués pour en retirer) : mesure de mise en page seule.
  def set_choices(count)
    page.execute_script(<<~JS, count)
      const card = document.querySelector('.kiosk-choices');
      card.querySelectorAll('.kiosk-choice[data-clone]').forEach((el) => el.remove());
      const choices = [...card.querySelectorAll('.kiosk-choice')];
      choices.forEach((el, i) => { el.style.display = i < arguments[0] ? '' : 'none'; });
      for (let i = choices.length; i < arguments[0]; i++) {
        const copy = choices[0].cloneNode(true); copy.dataset.clone = '1'; copy.textContent = `Choix ${i + 1}`;
        choices[choices.length - 1].after(copy);
      }
    JS
  end

  # r3 (geste du 08/12 06h41) : mot du titre coupé en plein mot. Un mot n'est jamais réparti sur deux lignes sans
  # césure : chaque mot du titre tient sur une seule ligne (mesuré caractère par caractère), dans les trois langues.
  def split_words
    page.evaluate_script(<<~JS)
      (() => { const bad = [];
        document.querySelectorAll(".kiosk-screen--layout .kiosk-zone h1").forEach((h1) => {
          const walker = document.createTreeWalker(h1, NodeFilter.SHOW_TEXT);
          for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            for (const m of node.data.matchAll(/\S+/g)) {
              const tops = new Set();
              for (let i = 0; i < m[0].length; i++) {
                const r = document.createRange(); r.setStart(node, m.index + i); r.setEnd(node, m.index + i + 1);
                const rect = r.getClientRects()[0]; if (rect) tops.add(Math.round(rect.top / 4));
              }
              if (tops.size > 1) bad.push(m[0]);
            }
          }
        });
        return bad; })()
    JS
  end

  def settled_split_words
    bad = split_words
    5.times { break if bad.empty?; sleep 0.2; bad = split_words }
    bad
  end

  # r3 bis (geste relecture2 08/12 08h02, Hall commun, DE, « Colonne + carte » paysage) : un mot insécable plus large que
  # sa colonne reste sur une ligne et DÉBORDE à l'horizontale (split_words ne le voit pas). Chaque mot du titre tient
  # dans la boîte de son titre ET dans l'écran, et le titre n'est jamais sous le plancher lisible (20 px).
  def words_outside
    page.evaluate_script(<<~JS)
      (() => { const bad = [];
        document.querySelectorAll(".kiosk-screen--layout .kiosk-zone h1").forEach((h1) => {
          const box = h1.getBoundingClientRect();
          if (parseFloat(getComputedStyle(h1).fontSize) < 19.9) bad.push(`police ${getComputedStyle(h1).fontSize}`);
          const walker = document.createTreeWalker(h1, NodeFilter.SHOW_TEXT);
          for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            for (const m of node.data.matchAll(/\S+/g)) {
              const r = document.createRange(); r.setStart(node, m.index); r.setEnd(node, m.index + m[0].length);
              for (const rect of r.getClientRects()) {
                if (rect.left < Math.max(box.left, 0) - 1 || rect.right > Math.min(box.right, window.innerWidth) + 1) bad.push(m[0]);
              }
            }
          }
        });
        return [...new Set(bad)]; })()
    JS
  end

  def settled_words_outside
    bad = words_outside
    5.times { break if bad.empty?; sleep 0.2; bad = words_outside }
    bad
  end

  let(:titles) do
    { "fr" => "Bienvenue à l'accueil des visiteurs", "de" => "Willkommen im Besucheranmeldungsterminal",
      "en" => "Welcome to the visitor registration desk" }
  end

  # Assemblage V2 (point 15 × point 17) : l'accueil du site remplace le bloc « Titre » quand il existe (inventaire du point
  # 15). Le titre long est posé dans le bloc « Titre », et aussi comme accueil du site quand `welcome` ; sans accueil,
  # c'est le bloc « Titre » lui-même que la tablette montre (lf-m1, Axionyx 07h59).
  def long_title!(document, welcome:)
    document["blocks"].find { |block| block["kind"] == "title" }["text"] = titles
    site_tenant.update_settings!(texts: { "welcome" => welcome ? titles : {} })
  end

  def expect_long_titles_wrap(welcome:)
    kiosk = create(:kiosk, site: site)
    activated = false
    %w[split stack centered full_bleed].each do |template|
      { landscape: [ 1024, 768 ], portrait: [ 768, 1024 ] }.each do |orientation, (width, height)|
        with_tenant(acme) do
          document = KioskLayoutDocument.from_theme(site_tenant).deep_dup
          document["orientations"].each_value { |layout| layout["template"] = template }
          long_title!(document, welcome: welcome)
          KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = document }.save!
          KioskPublication.publish!(site_tenant.reload, author: nil)
        end
        page.current_window.resize_to(width, height)
        activated ? page.refresh : activate_kiosk(kiosk) # une activation, puis la version publiée relue au rechargement
        activated = true
        expect(page).to have_no_css("body > .flash", wait: 12)
        click_button "Acme SA"
        expect(page).to have_css(".kiosk-screen--layout[data-template='#{template}']")
        { "Français" => "fr", "Deutsch" => "de", "English" => "en" }.each do |button, locale|
          click_button button
          expect(page).to have_css(".kiosk-zone h1", text: titles[locale].split.last)
          expect(settled_split_words).to eq([]), "#{template} #{orientation} #{locale} : #{split_words.inspect}"
          expect(settled_words_outside).to eq([]), "#{template} #{orientation} #{locale} : #{words_outside.inspect}"
          expect(settled_misplaced).to eq([]), "#{template} #{orientation} #{locale} : #{misplaced.inspect}"
        end
      end
    end
  end

  it "titre long en français, allemand (mot composé long) et anglais : retour à la ligne entre les mots, jamais en plein mot" do
    expect_long_titles_wrap(welcome: true)
  end

  # Combinaison exacte du geste (relecture2 08/12 08h02, capture pt17b/r3-hall-split-paysage-de.png ; reproduit en WebKit
  # seul à 08h28 : le h1 s'élargit au mot, 439 px pour une colonne de 369, densité 0, 36 px) : site « Hall commun » sans logo, accueil allemand « Willkommen am Besucheranmeldungsterminal im Empfangsbereich », tablette
  # 1024 × 768 SANS bandeau de démonstration (les 32 px du bandeau resserraient l'écran pour une autre raison et
  # masquaient le défaut), « Colonne + carte » (split) : le mot élargissait le titre au-delà de sa colonne.
  def hall_commun!(title)
    allow(Seuil::Demo).to receive(:enabled?).and_return(false) # comme sur la pile du geste : pas de bandeau de démonstration
    site.update!(name: "Hall commun")
    site_tenant.logo.purge
    site_tenant.update_settings!(texts: { "welcome" => { "fr" => "Bienvenue au hall commun : merci de vous annoncer ici et de patienter, un collaborateur viendra à la réception", "de" => title } })
  end

  # hyphenation: false : moteur sans dictionnaire de césure, rejoué par une règle de la feuille (CSSOM, permis par la CSP).
  def open_in_german(template, title, hyphenation: true)
    publish_template(template)
    page.current_window.resize_to(1024, 768)
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_no_css("body > .flash", wait: 12)
    page.refresh # suite du geste (relecture2 08h28) : tablette rechargée après la publication, Deutsch, puis l'entité
    unless hyphenation
      page.execute_script("document.styleSheets[0].insertRule('body.kiosk .kiosk-zone h1 { -webkit-hyphens: manual !important; hyphens: manual !important; }', document.styleSheets[0].cssRules.length)")
    end
    click_button "Deutsch"
    click_button "Acme SA"
    expect(page).to have_css(".kiosk-screen--layout[data-template='#{template}'] .kiosk-zone h1", text: title.split.last)
  end

  it "Hall commun, allemand « Besucheranmeldungsterminal », « Colonne + carte » paysage, sans bandeau : le mot tient dans sa colonne" do
    title = "Willkommen am Besucheranmeldungsterminal im Empfangsbereich"
    hall_commun!(title)
    # WebKit : tablette iPad émulée (mobile, ×2, tactile), comme le geste de relecture2 ; le poste de bureau 1280 × 800
    # de la passe WebKit ne reproduisait pas le défaut.
    Capybara.using_driver(engine == "webkit" ? :ipad_webkit_landscape : Capybara.current_driver) do
      open_in_german("split", title)
      expect([ settled_words_outside, settled_split_words ]).to eq([ [], [] ]), words_outside.inspect
    end
  end

  # Même moteur sans césure, mot encore trop large au plus serré : plancher de police, puis coupe en dernier recours.
  it "moteur sans césure, mot plus large que sa colonne au plus serré : police réduite au plancher lisible (20 px), puis coupé, jamais hors écran" do
    title = "Willkommen am Besucheranmeldungsterminalempfangsbereichsverwaltung"
    hall_commun!(title)
    open_in_german("split", title, hyphenation: false)
    expect(settled_words_outside).to eq([]), words_outside.inspect
  end

  it "site SANS accueil : le titre long du bloc « Titre » (3 langues), retour à la ligne entre les mots, jamais en plein mot" do
    expect_long_titles_wrap(welcome: false)
  end

  %w[split stack centered full_bleed].each do |template|
    { landscape: [ 1024, 768 ], portrait: [ 768, 1024 ] }.each do |orientation, (width, height)|
      it "« #{template} » #{orientation} #{width}×#{height} : accueil partagé réel (6 contrôles), puis 1 à 6 choix, rien hors écran" do
        publish_template(template)
        page.current_window.resize_to(width, height)
        activate_kiosk(create(:kiosk, site: site))
        expect(page).to have_no_css("body > .flash", wait: 12)
        click_button "Acme SA"
        expect(page).to have_css(".kiosk-screen--layout[data-template='#{template}']")
        expect(page).to have_button("Continuer sur mon téléphone").and have_button("Changer d'entreprise")
        expect(misplaced).to eq([]), "réel : #{misplaced.inspect}"
        FileUtils.mkdir_p(Rails.root.join("tmp/recette/captures/v2-lot4/point17"))
        page.save_screenshot(Rails.root.join("tmp/recette/captures/v2-lot4/point17/#{engine}-#{template}-#{orientation}.png").to_s)
        (1..6).each do |count|
          set_choices(count)
          expect(settled_misplaced).to eq([]), "#{count} choix : #{misplaced.inspect}"
        end
        # Langue aux libellés les plus longs (revue de code pk-m2) : allemand, 6 choix.
        click_button "Deutsch"
        expect(page).to have_css("html[lang='de'], .lang__button--active[lang='de']")
        set_choices(6)
        expect(settled_misplaced).to eq([]), "allemand, 6 choix : #{misplaced.inspect}"
      end
    end
  end

  # Revue Axionyx 03h59 : même assertion dans le JUMEAU du Studio (même KioskFrame, cadre à la taille de la tablette).
  %i[landscape portrait].each do |orientation|
    it "jumeau du Studio, « centered » en #{orientation} : 1 à 6 choix et allemand, rien hors écran" do
      map_groups!(acme)
      publish_template("centered")
      page.current_window.resize_to(1440, 1000)
      sign_in_through_ui("b.keller")
      within("nav.sidebar") { click_link "Studio de la tablette" }
      within("nav.studio-tabs") { click_button "Apparence" }
      click_button "Portrait" if orientation == :portrait # le bouton de la barre propose l'autre orientation
      within_frame(find("iframe.tablet-twin__screen", wait: 10)) do
        expect(page).to have_css(".kiosk-screen--layout[data-template='centered']", wait: 15)
        expect(settled_misplaced).to eq([]), "jumeau : #{misplaced.inspect}"
        (1..6).each do |count|
          set_choices(count)
          expect(settled_misplaced).to eq([]), "jumeau, #{count} choix : #{misplaced.inspect}"
        end
      end
    end
  end
end
