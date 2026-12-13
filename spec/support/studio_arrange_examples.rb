# frozen_string_literal: true

# Point 17 (CDC E2 « comme un wix … drag and drop », E3, P5) : sur la tablette simulée du Studio, l'administrateur
# attrape un bloc et le dépose à une place valide d'une zone du gabarit ; effet immédiat dans la simulation, la vraie
# tablette identique après Publier. Exemples partagés par Chromium (spec/system/admin/studio_arrange_spec.rb), Safari
# (spec/system/webkit/studio_arrange_webkit_spec.rb : souris ET doigt) et Firefox (spec/system/firefox/…).
module StudioArrange
  def open_appearance_arrange
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    within("nav.studio-tabs") { click_button "Apparence" }
    expect(page).to have_css("[data-testid='appearance-tab'] [data-testid='appearance-blocks']")
    within_frame(twin_frame) do
      expect(page).to have_css("body.kiosk--arranging .kiosk-screen--layout [data-block-id='language']", wait: 15)
    end
    # Brouillon de l'onglet rendu ET mesuré par la tablette simulée : plus de nouveau rendu pendant le premier geste
    # (WebKit perdait 1 glisser sur 4 quand la part de l'onglet arrivait pendant le geste).
    expect(page).to have_css("[data-testid='appearance-blocks'][data-twin-ready='true']", wait: 15)
  end

  def twin_frame = find("iframe.tablet-twin__screen", wait: 10)
  def status_text = page.evaluate_script("document.querySelector('[data-testid=arrange-status]').textContent")

  # Point de la page du Studio (coordonnées CSS) qui correspond à un point de la tablette simulée (mise à l'échelle).
  def twin_point(selector, dx: 0.5, dy: 0.5, offset_y: 0)
    page.evaluate_script(<<~JS)
      (() => { const f = document.querySelector('iframe.tablet-twin__screen'); const fr = f.getBoundingClientRect();
        const sx = fr.width / f.contentWindow.innerWidth, sy = fr.height / f.contentWindow.innerHeight;
        const r = f.contentDocument.querySelector(#{selector.to_json}).getBoundingClientRect();
        return { x: fr.left + (r.left + r.width * #{dx}) * sx, y: fr.top + (r.top + r.height * #{dy} + #{offset_y}) * sy }; })()
    JS
  end

  # Glisser à la souris (pointerType « mouse »), à cadence humaine. La tablette simulée est d'abord centrée dans la
  # fenêtre (Firefox du banc : fenêtre moins haute, le pied de la tablette était sous le bord), puis les points sont lus.
  def mouse_drag(from_selector, to_selector, to: {})
    page.execute_script("document.querySelector('iframe.tablet-twin__screen').scrollIntoView({ block: 'center' })")
    from = twin_point(from_selector)
    to = twin_point(to_selector, **to)
    page.driver.with_playwright_page do |pw|
      pw.mouse.move(from["x"], from["y"])
      pw.mouse.down
      pw.mouse.move(from["x"] + 4, from["y"] + 12, steps: 4)
      pw.mouse.move(to["x"], to["y"], steps: 14)
      pw.mouse.up
    end
  end

  # Glisser au doigt : évènements pointer de type « touch » envoyés DANS la tablette simulée (Playwright ne sait pas
  # faire glisser un doigt ; même chemin de code que l'iPad : pointerdown/move/up, pointerType « touch »).
  def touch_drag(from_selector, to_selector, to_dy: 0.0, to_offset_y: -6)
    within_frame(twin_frame) do
      page.execute_script(<<~JS)
        (() => { const d = document, src = d.querySelector(#{from_selector.to_json}).getBoundingClientRect();
          const dst = d.querySelector(#{to_selector.to_json}).getBoundingClientRect();
          const a = { x: src.left + src.width / 2, y: src.top + src.height / 2 };
          const b = { x: dst.left + dst.width / 2, y: dst.top + dst.height * #{to_dy} + #{to_offset_y} };
          const fire = (type, p, target) => (target || d.elementFromPoint(p.x, p.y)).dispatchEvent(new PointerEvent(type,
            { bubbles: true, cancelable: true, composed: true, pointerId: 7, pointerType: 'touch', isPrimary: true,
              clientX: p.x, clientY: p.y, buttons: type === 'pointerup' ? 0 : 1 }));
          const start = d.elementFromPoint(a.x, a.y); fire('pointerdown', a, start);
          for (let i = 1; i <= 12; i++) fire('pointermove', { x: a.x + (b.x - a.x) * i / 12, y: a.y + (b.y - a.y) * i / 12 }, start);
          fire('pointerup', b, start); })()
      JS
    end
  end

  def twin_zone_ids(zone)
    within_frame(twin_frame) do
      page.evaluate_script("[...document.querySelectorAll(\".kiosk-screen--layout [data-zone='#{zone}'] > [data-block-id]\")].map((e) => e.dataset.blockId)")
    end
  end

  # Le brouillon déplacé arrive à la tablette simulée par message (puis mesure, annulation éventuelle) : relu jusqu'à 3 s.
  def twin_zone_ids_eventually(zone, expected)
    ids = twin_zone_ids(zone)
    15.times { break if ids == expected; sleep 0.2; ids = twin_zone_ids(zone) }
    ids
  end

  # Obligatoires (actions, langue, confidentialité) entièrement dans l'écran de la tablette simulée, cibles ≥ 44 px.
  def required_problems
    within_frame(twin_frame) do
      page.evaluate_script(<<~JS)
        (() => { const bad = [];
          ['actions', 'language', 'privacy_link'].forEach((kind) => {
            const el = document.querySelector(`.kiosk-screen--layout [data-block='${kind}']`);
            if (!el) return bad.push(`${kind} absent`);
            const r = el.getBoundingClientRect();
            if (!r.width || r.top < -1 || r.left < -1 || r.bottom > innerHeight + 1 || r.right > innerWidth + 1) bad.push(`${kind} hors écran`);
            el.querySelectorAll('button, a').forEach((b) => { const t = b.getBoundingClientRect();
              if (t.width && (t.width < 43.5 || t.height < 43.5)) bad.push(`${kind} : cible ${Math.round(t.width)}×${Math.round(t.height)}`); });
          });
          return bad; })()
      JS
    end
  end
end

RSpec.shared_examples "glisser-déposer des blocs sur la tablette simulée" do |pointer|
  include StudioArrange

  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:site_tenant) { site.site_tenant_for(acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = KioskLayoutDocument.from_theme(site_tenant) }.save!
      KioskPublication.publish!(site_tenant.reload, author: nil)
    end
    page.current_window.resize_to(1440, 1000)
  end

  it "#{pointer} : la langue glisse de la colonne à la zone principale, au-dessus des boutons ; effet immédiat, puis la vraie tablette après Publier" do
    open_appearance_arrange
    expect(twin_zone_ids("aside")).to eq(%w[logo title language])
    if pointer == "doigt"
      touch_drag("[data-block-id='language']", "[data-block-id='actions']", to_dy: 0.0, to_offset_y: -6)
    else
      mouse_drag("[data-block-id='language']", "[data-block-id='actions']", to: { dy: 0.0, offset_y: -6 })
    end
    expect(page).to have_css("[data-testid='arrange-status']", text: "« Langue » déplacé : Zone principale, place 1.", visible: :all)
    expect(twin_zone_ids_eventually("main", %w[language actions])).to eq(%w[language actions])
    expect(twin_zone_ids("aside")).to eq(%w[logo title])
    expect(required_problems).to eq([])

    click_button "Enregistrer"
    expect(page).to have_css("[data-testid='appearance-tab'] [role='status']", text: "Brouillon enregistré")
    with_tenant(acme) { KioskPublication.publish!(site_tenant.reload, author: nil) }
    page.current_window.resize_to(1024, 768)
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css(".kiosk-screen--layout [data-zone='main'] > [data-block-id='language'] + [data-block-id='actions']")
  end

  it "#{pointer} : une zone pleine refuse le dépôt (rien ne bouge, message)" do
    open_appearance_arrange
    # Pied : 2 blocs sur 3 au plus ; le logo y va (3/3), puis le titre est refusé.
    if pointer == "doigt"
      touch_drag("[data-block-id='logo']", "[data-block-id='privacy']", to_dy: 0.5, to_offset_y: 0)
    else
      mouse_drag("[data-block-id='logo']", "[data-block-id='privacy']", to: { dx: 0.9 })
    end
    # La place exacte dans la rangée du pied dépend des largeurs de texte du moteur : seule l'appartenance compte ici.
    footer = twin_zone_ids("footer")
    15.times { break if footer.sort == %w[logo privacy site_name]; sleep 0.2; footer = twin_zone_ids("footer") }
    expect(footer.sort).to eq(%w[logo privacy site_name]), status_text
    if pointer == "doigt"
      touch_drag("[data-block-id='title']", "[data-block-id='privacy']", to_dy: 0.5, to_offset_y: 0)
    else
      mouse_drag("[data-block-id='title']", "[data-block-id='privacy']", to: { dx: 0.9 })
    end
    expect(page).to have_css("[data-testid='arrange-status']", text: "Zone « Pied de page » pleine (3 blocs au plus) : dépôt refusé.", visible: :all)
    expect(twin_zone_ids("footer")).to eq(footer)
    expect(twin_zone_ids("aside")).to eq(%w[title language])
  end
end

# Écart Chromium/WebKit de la démo e33b6b0e (Axionyx 08/12 15h16, qualifié par Axionyx) : quand la
# tablette simulée est défilée hors de la vue (page de 1440×900, on descend jusqu'aux boutons ↑ ↓), WebKit ne lui donne
# plus aucune image ; la mesure des garde-fous (deux requestAnimationFrame) ne partait jamais et le Studio annulait au
# bout de 2 s TOUT déplacement en disant « un élément obligatoire serait sorti de l'écran ». Les deux moteurs, même
# geste, même verdict : accepté quand rien ne sort, refusé avec le message du garde-fou quand un bloc sort vraiment.
RSpec.shared_examples "garde-fous mesurés, tablette simulée hors de la vue" do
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
    page.current_window.resize_to(1440, 900)
  end

  # Amène le bouton au milieu de la vue et prouve que la tablette simulée est alors entièrement hors de la vue.
  def bring_into_view_without_twin(selector)
    page.execute_script("document.querySelector(arguments[0]).scrollIntoView({ block: 'center' })", selector)
    rect = page.evaluate_script(<<~JS)
      (() => { const r = document.querySelector('iframe.tablet-twin__screen').getBoundingClientRect();
        return { top: r.top, bottom: r.bottom, vh: innerHeight }; })()
    JS
    expect(rect["bottom"] <= 0 || rect["top"] >= rect["vh"]).to be(true), "tablette simulée encore visible : #{rect}"
  end

  def zone_rows(zone) = all("[data-zone-list='#{zone}'] [data-block-row]").map { |row| row["data-block-row"] }

  it "↑ sur le Texte, tablette hors de la vue : déplacement ACCEPTÉ (rien ne sort), jamais annulé après le délai" do
    open_appearance_arrange
    find("[data-testid='text-block-add']").click
    expect(page).to have_css("[data-zone-list='main'] [data-block-row='text']")
    expect(twin_zone_ids_eventually("main", %w[actions text])).to eq(%w[actions text])
    sleep 0.5 # jugement du brouillon avec le Texte (rendu de la tablette simulée) avant le geste
    bring_into_view_without_twin("[data-testid='block-up-text']")
    find("[data-testid='block-up-text']").click
    expect(page).to have_css("[data-testid='arrange-status']", text: "« Texte » déplacé : Zone principale, place 1.", visible: :all)
    sleep 2.6 # au-delà du délai de jugement (2 s) : le déplacement doit être resté
    expect(status_text).to eq("« Texte » déplacé : Zone principale, place 1.")
    expect(zone_rows("main")).to eq(%w[text actions])
    expect(page).to have_button("Enregistrer", disabled: false)
  end

  # kd-m4 (revue Axionyx de d3b41fd0) : tourner la tablette simulée la remesure ; elle redevient « prête » sans
  # nouveau brouillon, dans l'orientation montrée, et revient prête en paysage.
  it "tablette tournée en portrait puis en paysage : remesurée, de nouveau prête à chaque fois" do
    open_appearance_arrange
    within(".studio-twin__tools") { click_button "Portrait" }
    expect(page).to have_css("[data-testid='appearance-blocks'][data-twin-ready='true']", wait: 10)
    within(".studio-twin__tools") { click_button "Paysage" }
    expect(page).to have_css("[data-testid='appearance-blocks'][data-twin-ready='true']", wait: 10)
  end

  it "vrai défaut, tablette hors de la vue : le bloc qui sortirait de l'écran est REFUSÉ avec le message du garde-fou" do
    open_appearance_arrange
    within_frame(twin_frame) do
      page.execute_script(<<~JS)
        const sheet = [...document.styleSheets].find((s) => { try { return s.cssRules.length >= 0; } catch { return false; } });
        sheet.insertRule("body.kiosk .kiosk-screen--layout [data-zone='footer'] > [data-block='actions'] { position: relative; top: 2000px; }", sheet.cssRules.length);
      JS
    end
    bring_into_view_without_twin("[data-testid='block-down-actions']")
    find("[data-testid='block-down-actions']").click
    expect(page).to have_css("[data-testid='arrange-status']",
                             text: "Déplacement de « Boutons d'arrivée et de départ » annulé : un élément obligatoire serait sorti de l'écran ou deviendrait trop petit.",
                             visible: :all, wait: 5)
    expect(zone_rows("main")).to eq(%w[actions])
    expect(page).to have_button("Enregistrer", disabled: true)
  end
end
