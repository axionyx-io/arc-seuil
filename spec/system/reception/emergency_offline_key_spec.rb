# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-05, DISP-03, SECU-02 (GO d'Axionyx du 28/11 12h1x, lot C).
# La clé de la copie d'urgence hors ligne n'est plus lisible par script : elle est générée par la page (WebCrypto,
# extractable: false), gardée en IndexedDB comme objet CryptoKey jamais exporté, et rattachée au marqueur de session
# du cookie `seuil_offline_id` (HMAC côté serveur, sans secret). Aucun cookie ni stockage lisible ne permet de
# déchiffrer la copie ; elle se déchiffre toujours hors ligne ; déconnexion, changement d'entité ou marqueur modifié
# la rendent illisible et l'effacent, clé comprise ; le service worker v3 ne garde que la page de repli, v2 purgé.
# Limite qui reste par nature : un script exécuté sur le même site peut UTILISER la clé tant qu'elle est là, jamais la
# copier.
RSpec.describe "Copie d'urgence hors ligne : clé non extractible", :aggregate_failures, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: site), site: site, visitor: create(:visitor, first_name: "Marie", last_name: "Curie")) }
  end

  def evaluate(script) = page.driver.with_playwright_page { |playwright| playwright.evaluate(script) }
  def offline!(value) = page.driver.with_playwright_page { |playwright| playwright.context.set_offline(value) }

  def offline_reload
    offline!(true)
    page.driver.with_playwright_page { |playwright| playwright.reload }
  end

  def cache_names = evaluate("async () => await caches.keys()")
  def emergency_caches = cache_names.select { |name| name.start_with?("seuil-emergency") }

  def wait_for_copy
    40.times do
      break if evaluate(copy_count_js).to_i.positive?

      sleep 0.25
    end
    expect(evaluate(copy_count_js)).to be_positive
  end

  def copy_count_js
    <<~JS
    async () => {
      let n = 0;
      for (const name of await caches.keys()) {
        if (!name.startsWith('seuil-emergency')) continue;
        n += (await (await caches.open(name)).keys()).length;
      }
      return n;
    }
    JS
  end

  # Toutes les valeurs de toutes les bases IndexedDB de l'origine : clés (type, extractible, export refusé ?) et
  # autres valeurs (chaînes et nombres).
  def idb_dump_js
    <<~JS
    async () => {
      const out = { keys: [], others: [], databases: [] };
      const walk = async (value) => {
        if (value instanceof CryptoKey) {
          let exported = true;
          try { await crypto.subtle.exportKey('raw', value); } catch { exported = false; }
          let jwk = true;
          try { await crypto.subtle.exportKey('jwk', value); } catch { jwk = false; }
          out.keys.push({ type: value.type, extractable: value.extractable, exported, jwk, algorithm: value.algorithm.name });
        } else if (value && typeof value === 'object') {
          if (value instanceof ArrayBuffer || ArrayBuffer.isView(value)) { out.others.push({ bytes: value.byteLength }); return; }
          for (const v of Object.values(value)) await walk(v);
        } else if (value !== undefined && value !== null) {
          out.others.push(String(value));
        }
      };
      for (const info of await indexedDB.databases()) {
        out.databases.push(info.name);
        const db = await new Promise((ok, ko) => { const r = indexedDB.open(info.name); r.onsuccess = () => ok(r.result); r.onerror = () => ko(r.error); });
        for (const store of Array.from(db.objectStoreNames)) {
          const values = await new Promise((ok, ko) => { const r = db.transaction(store).objectStore(store).getAll(); r.onsuccess = () => ok(r.result); r.onerror = () => ko(r.error); });
          for (const v of values) await walk(v);
        }
        db.close();
      }
      return out;
    }
    JS
  end

  # Essaie de déchiffrer la première copie rangée avec chaque valeur candidate (cookies, localStorage,
  # sessionStorage, valeurs non-clés d'IndexedDB) : brute (hex ou base64) ou dérivée comme le faisait le lot 2
  # (SHA-256 de « seuil-offline:enc:<valeur> »), avec l'AAD du lot 2 et celle liée au marqueur. Rend les
  # candidats qui ouvrent la copie (doit être vide), et si la CryptoKey d'IndexedDB l'ouvre (contrôle positif).
  def decrypt_probe_js
    <<~JS
    async (extra) => {
      const enc = new TextEncoder();
      const b64 = (v) => Uint8Array.from(atob(v || ''), (c) => c.charCodeAt(0));
      let entry = null;
      for (const name of await caches.keys()) {
        if (!name.startsWith('seuil-emergency')) continue;
        const cache = await caches.open(name);
        const [request] = await cache.keys();
        if (request) { entry = { request, response: await cache.match(request) }; break; }
      }
      if (!entry) return { error: 'no-copy' };
      const url = new URL(entry.request.url);
      const expires = entry.response.headers.get('X-Seuil-Offline-Expires-At');
      const iv = b64(entry.response.headers.get('X-Seuil-Meta-IV'));
      const sealed = b64(entry.response.headers.get('X-Seuil-Meta'));
      // [origine, valeur] : seule l'origine est rendue, jamais la valeur.
      const candidates = extra.map((v, i) => [`indexeddb:${i}`, v]);
      for (const part of document.cookie.split(/;\\s*/)) { const i = part.indexOf('='); if (i > 0) { candidates.push([`cookie:${part.slice(0, i)}`, part.slice(i + 1)]); candidates.push([`cookie:${part.slice(0, i)}`, decodeURIComponent(part.slice(i + 1))]); } }
      for (const [label, store] of [['localStorage', localStorage], ['sessionStorage', sessionStorage]]) for (let i = 0; i < store.length; i += 1) { candidates.push([label, store.key(i)]); candidates.push([label, store.getItem(store.key(i))]); }
      const markers = candidates.map(([, v]) => v);
      const aads = [`${url.pathname}${url.search}|${expires}`, ...markers.map((m) => `${url.pathname}${url.search}|${expires}|${m}`)];
      const opens = async (key) => {
        for (const aad of aads) {
          try { await crypto.subtle.decrypt({ name: 'AES-GCM', iv, additionalData: enc.encode(aad) }, key, sealed); return true; } catch {}
        }
        return false;
      };
      const raws = (v) => {
        const out = [];
        if (/^[0-9a-f]{64}$/i.test(v)) out.push(Uint8Array.from(v.match(/../g), (h) => parseInt(h, 16)));
        try { const b = b64(v); if ([16, 24, 32].includes(b.length)) out.push(b); } catch {}
        return out;
      };
      const leaked = [];
      for (const [label, v] of candidates) {
        if (!v) continue;
        const material = [...raws(v), new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(`seuil-offline:enc:${v}`)))];
        for (const bytes of material) {
          const key = await crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['decrypt']);
          if (await opens(key)) { leaked.push(label); break; }
        }
      }
      let positive = false;
      for (const info of await indexedDB.databases()) {
        const db = await new Promise((ok) => { const r = indexedDB.open(info.name); r.onsuccess = () => ok(r.result); });
        for (const store of Array.from(db.objectStoreNames)) {
          const values = await new Promise((ok) => { const r = db.transaction(store).objectStore(store).getAll(); r.onsuccess = () => ok(r.result); });
          for (const value of values) for (const v of Object.values(value || {})) if (v instanceof CryptoKey && (await opens(v))) positive = true;
        }
        db.close();
      }
      return { leaked: [...new Set(leaked)], positive, candidates: candidates.length };
    }
    JS
  end

  def probe = page.driver.with_playwright_page { |playwright| playwright.evaluate(decrypt_probe_js, arg: idb_dump["others"].grep(String)) }
  def idb_dump = evaluate(idb_dump_js)
  def marker = evaluate("() => (document.cookie.split(/;\\s*/).find((c) => c.startsWith('seuil_offline_id=')) || '').slice(17)")

  # Set-Cookie de chaque réponse de /app vue par le navigateur pendant le parcours.
  def record_set_cookies
    seen = []
    page.driver.with_playwright_page do |playwright|
      playwright.on("response", ->(response) {
        next unless URI(response.url).path.start_with?("/app")

        header = response.header_value("set-cookie")
        seen.concat(header.to_s.split("\n")) if header
      })
    end
    seen
  end

  it "ne laisse aucun secret dans un cookie ni dans un stockage lisible ; IndexedDB ne garde qu'une CryptoKey non exportable" do
    set_cookies = record_set_cookies
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    wait_for_copy
    visit "/app" # rechargement : la même clé est reprise
    expect(page).to have_css("[data-testid='signed-in']")
    wait_for_copy

    result = probe
    expect(result["candidates"]).to be_positive
    expect(result["leaked"]).to eq([]) # aucun cookie ni stockage ne déchiffre la copie (rend l'origine, jamais la valeur)
    expect(result["positive"]).to be(true) # seule la CryptoKey d'IndexedDB l'ouvre
    expect(evaluate("() => document.cookie.split(/;\\s*/).map((c) => c.split('=')[0])")).not_to include("seuil_offline_key")
    expect(marker).to match(/\A[0-9a-f]{64}\z/)

    dump = idb_dump
    expect(dump["keys"]).to eq([ { "type" => "secret", "extractable" => false, "exported" => false, "jwk" => false, "algorithm" => "AES-GCM" } ])
    expect(dump["others"].grep(Hash)).to eq([]) # aucun octet brut rangé
    expect(dump["others"]).to all(satisfy { |v| v == marker || !v.match?(/\A[0-9a-f]{32,}\z/i) })
    expect(evaluate("() => localStorage.length + sessionStorage.length")).to eq(0)

    # Aucun en-tête Set-Cookie de /app ne porte une valeur pour l'ancienne clé ; le marqueur ne déchiffre rien.
    offline_values = set_cookies.grep(/\Aseuil_offline_key=/).map { |c| c[/\Aseuil_offline_key=([^;]*)/, 1] }
    expect(offline_values.reject(&:empty?)).to eq([])
    expect(set_cookies.grep(/\Aseuil_offline_id=[0-9a-f]{64};/)).not_to be_empty
  end

  it "déchiffre toujours la copie hors ligne, réseau coupé, avec la clé non extractible" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    wait_for_copy
    offline_reload
    expect(page).to have_css("[data-testid='offline-emergency'] a.pdf", text: "Acme")
    expect(page).to have_text("sur ce poste (Acme SA), avec son heure") # parenthèse seulement avec l'entité connue
    expect(find("[data-testid='offline-emergency'] a.pdf")["data-generated-at"]).to be_present
    expect(idb_dump["keys"].size).to eq(1)
    expect_accessible("page de repli hors ligne (copie déchiffrée)")
  ensure
    offline!(false)
  end

  it "efface la copie ET la clé à la déconnexion" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    wait_for_copy
    expect(idb_dump["keys"].size).to eq(1)
    find("[data-testid='account-menu']").click
    click_button "Se déconnecter"
    expect(page).to have_button("Continuer")
    expect(emergency_caches).to eq([])
    expect(idb_dump["keys"]).to eq([])
  end

  it "rend la copie illisible et l'efface, clé comprise, dès que le marqueur ne correspond plus" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    wait_for_copy
    evaluate("() => { document.cookie = 'seuil_offline_id=#{'b' * 64}; path=/app; samesite=strict'; }")
    offline_reload
    expect(page).to have_css("[data-testid='offline-emergency']", text: "procédure papier")
    expect(page).to have_no_css("a.pdf")
    expect(emergency_caches).to eq([])
    expect(idb_dump["keys"]).to eq([])
  ensure
    offline!(false)
  end

  it "à l'expiration de la session (marqueur disparu) : rien hors ligne, copie et clé effacées" do
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    wait_for_copy
    evaluate("() => { document.cookie = 'seuil_offline_id=; max-age=0; path=/app'; }")
    offline_reload
    expect(page).to have_css("[data-testid='offline-emergency']", text: "procédure papier")
    expect(emergency_caches).to eq([])
    expect(idb_dump["keys"]).to eq([])
  ensure
    offline!(false)
  end

  describe "rôle dans deux entités" do
    let(:globex) { create(:tenant, :globex) }

    before do
      create(:site, name: "Globex — dépôt", tenants: [ globex ])
      map_groups!(globex)
    end

    it "change de marqueur et de clé au changement d'entité : la copie de l'entité quittée est effacée" do
      sign_in_through_ui("a.martin")
      expect(page).to have_css("[data-testid='signed-in']")
      with_tenant(globex) { RoleAssignment.create!(user: User.find_by!(login: "a.martin"), role: Role.find_by!(key: "reception"), source: "manual") }
      visit "/app"
      click_button "Acme SA" if page.has_button?("Acme SA", wait: 2)
      expect(page).to have_css("[data-testid='signed-in']")
      wait_for_copy
      before_marker = marker
      before_caches = emergency_caches
      find("[data-testid='account-menu']").click
      click_link "Changer d'entité"
      click_button "Globex SA"
      expect(page).to have_css("[data-testid='signed-in']")
      wait_for_copy
      expect(marker).to match(/\A[0-9a-f]{64}\z/).and(satisfy { |m| m != before_marker })
      expect(emergency_caches & before_caches).to eq([])
      expect(idb_dump["keys"].size).to eq(1)
      expect(idb_dump["others"]).to include(marker)
      expect(idb_dump["others"]).not_to include(before_marker)
      offline_reload
      expect(page).to have_css("[data-testid='offline-emergency'] a.pdf", text: "Globex")
      expect(page).to have_no_css("a.pdf", text: "Acme")
    ensure
      offline!(false)
    end
  end

  it "le service worker v4 ne garde que la page de repli et purge les coquilles v2 et v3 et les copies v2" do
    visit "/app"
    evaluate(<<~JS)
      async () => {
        await (await caches.open('seuil-app-offline-v2')).put('/app-emergency-offline.html', new Response('v2'));
        await (await caches.open('seuil-app-offline-v3')).put('/app-emergency-offline.html', new Response('sur ce poste ()'));
        await (await caches.open('seuil-emergency-v2-0123456789abcdef0123456789abcdef')).put('/app/emergency.pdf?site=x', new Response('old'));
      }
    JS
    sign_in_through_ui("a.martin")
    expect(page).to have_css("[data-testid='signed-in']")
    wait_for_copy
    40.times { cache_names.include?("seuil-app-offline-v4") && !cache_names.include?("seuil-app-offline-v3") ? break : sleep(0.25) }
    names = cache_names
    expect(names).to include("seuil-app-offline-v4")
    expect(names).not_to include("seuil-app-offline-v3") # l'ancienne page de repli (« () ») est effacée
    expect(names.grep(/-v2/)).to eq([])
    shell = evaluate("async () => (await (await caches.open('seuil-app-offline-v4')).keys()).map((r) => new URL(r.url).pathname)")
    expect(shell).to contain_exactly("/app-emergency-offline.html", "/app-emergency-offline.js")
    expect(emergency_caches.grep(/\Aseuil-emergency-v3-[0-9a-f]{32}\z/).size).to eq(emergency_caches.size)
  end
end
