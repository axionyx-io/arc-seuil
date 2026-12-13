# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 (point 17, P5 : garde-fous MESURÉS sur le rendu de la tablette simulée).
# kn-m2 (lot RELIQUAT, Axionyx 09/12 18:50Z) : la remesure sans nouveau brouillon (bridge.ts, écouteurs « resize » de
# la fenêtre du cadre et « loadingdone » de document.fonts, revue kd-m4 / kd-m5) est prouvée SANS AUCUN message du
# Studio : le cadre est redimensionné directement (aucun « arrange », aucune « parts »), puis une police lente arrive
# dans la tablette simulée. Chaque fois, un nouveau rapport « guards » doit partir, et la tablette ne doit avoir reçu
# aucun message du Studio entre-temps. Retirer l'un des deux écouteurs rend l'exemple correspondant rouge.
RSpec.describe "Studio : la tablette simulée se remesure seule (kn-m2)", :roles, type: :system do
  include StudioArrange

  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:site_tenant) { site.site_tenant_for(acme) }
  # Vraie police du dépôt (public/fonts), retardée par la route de Playwright puis servie par l'application.
  let(:slow_font_path) { "/fonts/roboto-condensed-latin-700-normal.woff2?kn-m2-lente" }

  # Chromium relance « loading » / « loadingdone » sur document.fonts à chaque redimensionnement, polices déjà là :
  # l'écouteur « loadingdone » remesurerait seul et cacherait l'absence de l'écouteur « resize ». Pour cet exemple,
  # TEST SEUL (aucun changement de produit), les écouteurs « loadingdone » de la page sont rendus muets sur demande,
  # par un script posé avant le chargement (cadre compris) : la nouvelle mesure ne peut venir que de « resize ».
  let(:mute_loadingdone) { <<~JS }
    (() => {
      const add = FontFaceSet.prototype.addEventListener, remove = FontFaceSet.prototype.removeEventListener;
      const wrapped = new WeakMap();
      FontFaceSet.prototype.addEventListener = function (type, fn, options) {
        if (type !== "loadingdone" || typeof fn !== "function") return add.call(this, type, fn, options);
        const muted = function (event) { if (!window.__knMuteFonts) return fn.call(this, event); };
        wrapped.set(fn, muted);
        return add.call(this, type, muted, options);
      };
      FontFaceSet.prototype.removeEventListener = function (type, fn, options) {
        return remove.call(this, type, wrapped.get(fn) || fn, options);
      };
    })();
  JS

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = KioskLayoutDocument.from_theme(site_tenant) }.save!
    end
    page.current_window.resize_to(1440, 1000)
  end

  # Côté Studio : chaque rapport « guards » reçu de la tablette simulée, horodaté. Côté tablette : chaque message reçu
  # du Studio, horodaté. Posés après l'ouverture (le pont écoute déjà).
  def install_recorders
    page.execute_script(<<~JS)
      window.__knGuards = [];
      window.addEventListener("message", (e) => {
        const d = e.data;
        if (d && d.source === "seuil-twin" && d.type === "guards") window.__knGuards.push(Date.now());
      });
    JS
    within_frame(twin_frame) do
      page.execute_script(<<~JS)
        window.__knFromStudio = [];
        window.addEventListener("message", (e) => {
          const d = e.data;
          if (d && d.source === "seuil-twin") window.__knFromStudio.push([Date.now(), d.type]);
        });
      JS
    end
  end

  def guards_times = page.evaluate_script("window.__knGuards.slice()")
  def studio_messages = within_frame(twin_frame) { page.evaluate_script("window.__knFromStudio.slice()") }

  # Plus aucun rapport depuis 800 ms : la mesure du brouillon d'ouverture est passée, plus rien en route. Attentes
  # bornées par le helper commun de Capybara (page.document.synchronize), jamais de sleep à la main (revue rk-m1).
  def wait_for_quiet
    page.document.synchronize(10) do
      now = page.evaluate_script("Date.now()")
      raise Capybara::ExpectationNotMet, "la tablette simulée ne se tait pas" if now - (guards_times.last || 0) < 800
      now
    end
  end

  # Rapports « guards » reçus depuis « mark » ; vide si aucun n'est venu dans le délai (l'attente de l'exemple le dit).
  def guards_after(mark, wait: 5)
    page.document.synchronize(wait) do
      after = guards_times.select { |t| t >= mark }
      raise Capybara::ExpectationNotMet, "aucun rapport" if after.empty?
      after
    end
  rescue Capybara::ExpectationNotMet
    []
  end

  # La police lente est déclarée et demandée dans la tablette simulée ; rend l'heure de son arrivée (ou l'erreur).
  def load_slow_font
    within_frame(twin_frame) do
      page.execute_script(<<~JS)
        window.__knFontAt = null;
        const face = new FontFace("KnM2Lente", "url(#{slow_font_path})");
        document.fonts.add(face);
        face.load().then(() => { window.__knFontAt = Date.now(); }, (e) => { window.__knFontErr = String(e); });
      JS
      # Patience de 15 s pour 1,5 s de retenue (revue rk-m2 : pas de faux rouge sous forte charge).
      font_at = begin
        page.document.synchronize(15) do
          page.evaluate_script("window.__knFontAt") || raise(Capybara::ExpectationNotMet, "police en route")
        end
      rescue Capybara::ExpectationNotMet
        nil
      end
      [ font_at, page.evaluate_script("window.__knFontErr || null") ]
    end
  end

  def frame_inner_width = within_frame(twin_frame) { page.evaluate_script("window.innerWidth") }

  it "cadre redimensionné sans message « arrange » : la tablette envoie une nouvelle mesure" do
    page.driver.with_playwright_page { |pw| pw.add_init_script(script: mute_loadingdone) }
    open_appearance_arrange
    within_frame(twin_frame) { page.execute_script("window.__knMuteFonts = true") }
    install_recorders
    mark = wait_for_quiet
    before_width = frame_inner_width
    # Le cadre change de taille par le CSSOM de la page du Studio (jamais par le Studio : aucun message envoyé).
    page.execute_script(<<~JS)
      const f = document.querySelector("iframe.tablet-twin__screen");
      f.style.width = (f.offsetWidth - 160) + "px";
    JS
    expect(frame_inner_width).not_to eq(before_width)
    expect(within_frame(twin_frame) { page.evaluate_script("window.__knMuteFonts") }).to be(true)
    expect(guards_after(mark)).not_to be_empty, "aucune mesure après le redimensionnement du cadre"
    expect(studio_messages.select { |t, _| t >= mark }).to eq([]), "le Studio a parlé à la tablette pendant l'essai"
  end

  it "police lente arrivée après coup : la tablette envoie une nouvelle mesure, une fois la police chargée" do
    page.driver.with_playwright_page do |pw|
      pw.route("**/*kn-m2-lente", lambda { |route, _request|
        sleep 1.5 # police lente : elle arrive bien après la mesure du brouillon d'ouverture
        route.continue
      })
    end
    open_appearance_arrange
    install_recorders
    mark = wait_for_quiet
    font_at, error = load_slow_font
    expect(font_at).to be_a(Numeric), "la police lente n'est jamais arrivée (#{error.inspect})"
    expect(font_at - mark).to be >= 1000 # elle est bien arrivée tard
    expect(guards_after(font_at - 50)).not_to be_empty, "aucune mesure après l'arrivée de la police"
    expect(studio_messages.select { |t, _| t >= mark }).to eq([]), "le Studio a parlé à la tablette pendant l'essai"
  end
end
