// Page de repli du back-office (URG-05, DISP-03, G5 PC3) : ne montre QUE la copie de la dernière session autorisée,
// encore valable sur ce poste. Clé : CryptoKey non extractible générée par la page de /app et
// gardée en IndexedDB, rattachée au marqueur du cookie `seuil_offline_id` (posé par le serveur pour cette session et
// cette entité, expirant avec elle, sans secret). Marqueur absent ou différent de celui de la clé : rien n'est
// déchiffrable, copies ET clé sont effacées. Les copies expirées (8 h au plus, fin de journée du site au plus tard) sont
// effacées. Aucune requête réseau.
(async () => {
  const target = document.getElementById("lists");
  const owner = document.getElementById("owner");
  const ownerWrap = document.getElementById("owner-wrap");
  const PREFIX = "seuil-emergency";
  const paper = () => { target.textContent = "Aucune copie hors ligne valable sur ce poste : utilisez la procédure papier."; };
  const match = document.cookie.split(/;\s*/).find((part) => part.startsWith("seuil_offline_id="));
  const marker = match ? match.slice("seuil_offline_id=".length) : "";

  const idb = (req) => new Promise((ok, ko) => { req.onsuccess = () => ok(req.result); req.onerror = () => ko(req.error); });
  const withStore = async (mode, body) => {
    const open = indexedDB.open("seuil-offline", 1);
    open.onupgradeneeded = () => open.result.createObjectStore("keys");
    const db = await idb(open);
    try { return await body(db.transaction("keys", mode).objectStore("keys")); } finally { db.close(); }
  };
  const forget = () => withStore("readwrite", (store) => idb(store.clear())).catch(() => undefined);

  let record = null;
  try { record = await withStore("readonly", (store) => idb(store.get("current"))); } catch { record = null; }
  let name = null;
  if (/^[0-9a-f]{64}$/.test(marker) && record && record.marker === marker && record.key instanceof CryptoKey) {
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`seuil-offline:name:${marker}`));
    const bytes = new Uint8Array(digest).slice(0, 16);
    name = `${PREFIX}-v3-${Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("")}`;
  } else {
    await forget(); // autre session, autre entité, session expirée ou marqueur modifié : la clé part avec les copies
  }
  for (const other of await caches.keys()) if (other.startsWith(PREFIX) && other !== name) await caches.delete(other);
  if (!name || !(await caches.has(name))) return paper();

  const cache = await caches.open(name);
  const aes = record.key;
  const decode = (value) => { try { return decodeURIComponent(value || ""); } catch { return ""; } };
  let shown = 0;
  for (const request of await cache.keys()) {
    const response = await cache.match(request);
    const expires = Date.parse(response.headers.get("X-Seuil-Offline-Expires-At") || "");
    if (!(expires > Date.now())) { await cache.delete(request); continue; }
    // Échéance et marqueur authentifiés (AAD) : prolongée, autre session ou copie altérée → déchiffrement refusé,
    // copie effacée.
    let pdf;
    let meta;
    try {
      const url = new URL(request.url);
      const aad = new TextEncoder().encode(`${url.pathname}${url.search}|${response.headers.get("X-Seuil-Offline-Expires-At")}|${marker}`);
      const bytes = (value) => Uint8Array.from(atob(value || ""), (c) => c.charCodeAt(0));
      const open = (iv, data) => crypto.subtle.decrypt({ name: "AES-GCM", iv: bytes(iv), additionalData: aad }, aes, data);
      meta = JSON.parse(new TextDecoder().decode(await open(response.headers.get("X-Seuil-Meta-IV"), bytes(response.headers.get("X-Seuil-Meta")))));
      pdf = await open(response.headers.get("X-Seuil-IV"), await response.arrayBuffer());
    } catch {
      await cache.delete(request);
      continue;
    }
    const generated = meta.generated_at;
    // Entité de la copie entre parenthèses, seulement quand elle est connue (« ce poste () »).
    if (owner && !owner.textContent && decode(meta.tenant)) {
      owner.textContent = decode(meta.tenant);
      if (ownerWrap) ownerWrap.hidden = false;
    }
    const link = document.createElement("a");
    link.className = "pdf";
    link.href = URL.createObjectURL(new Blob([pdf], { type: "application/pdf" }));
    link.target = "_blank";
    link.dataset.generatedAt = generated || "";
    link.textContent = `${decode(meta.site)} — ${generated ? new Date(generated).toLocaleString() : "?"}`;
    target.appendChild(link);
    shown += 1;
  }
  if (shown === 0) paper();
})();
