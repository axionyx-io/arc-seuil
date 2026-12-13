// Copie hors ligne de la liste d'urgence (URG-05, DISP-03, Q-L2-9) sur le poste d'accueil, pour un rôle autorisé
// (evacuation.manage, export.emergency ou export.all) seulement. Le PDF de chaque site est relu au chargement puis
// toutes les 15 min au plus (plus tôt avant une échéance, juste après minuit pour la copie bornée à la fin de journée :
// nextDelay), CHIFFRÉ (AES-GCM) et rangé dans un cache dont le nom dérive du marqueur de session. Échéances jugées à
// l'heure du serveur, rapportées à l'horloge du poste (localDeadline) : un poste mal réglé ne change pas la durée.
//
// Clé (GO d'Axionyx du 28/11 12h1x) : générée PAR LA PAGE avec WebCrypto, `extractable:
// false`, gardée en IndexedDB comme objet CryptoKey, jamais exportée ni écrite ailleurs. Elle est rattachée au marqueur
// du cookie `seuil_offline_id`, que le serveur pose (chemin /app seulement) pour la seule session autorisée et l'entité
// courante, avec l'expiration de la session : HMAC de la session et de l'entité, SANS secret (il ne déchiffre rien).
// Marqueur absent ou différent de celui de la clé (déconnexion, expiration, autre entité, autre session) : copies ET clé
// effacées. L'échéance de chaque copie et le marqueur sont authentifiés (AAD). Chaque copie expire après 8 h au plus,
// fin de journée du site au plus tard.
// Limite qui reste par nature : un script exécuté sur le même site peut UTILISER la clé tant qu'elle est là, jamais la
// copier.
// Purges : sites qui ne sont plus servis, copies expirées, autres sessions ou entités, déconnexion (message « clear »
// au service worker), rôle sans droit, session refusée (401/403) pendant que la page est ouverte.
export const REFRESH_MS = 15 * 60 * 1000;
// Relecture anticipée avant l'échéance d'une copie, et pas minimal entre deux relectures (passe WebKit du 28/11).
export const EXPIRY_MARGIN_MS = 60 * 1000;
export const MIN_DELAY_MS = 1000;
// Relecture juste après l'échéance d'une copie bornée à la fin de journée du site (début du nouveau jour).
export const AFTER_EXPIRY_MS = 250;
export const CACHE_PREFIX = "seuil-emergency";
export const CACHE_VERSION = "v3";
export const KEY_DB = "seuil-offline";
const KEY_STORE = "keys";
const KEY_RECORD = "current";
const MARKER_COOKIE = "seuil_offline_id";
const PDF_PATH = "/app/emergency.pdf";

export type StoredKey = { marker: string; key: CryptoKey };

// Magasin de la clé : IndexedDB en vrai, en mémoire dans Vitest.
export interface KeyStore {
  load(): Promise<StoredKey | null>;
  // Garde `key` pour `marker` sauf si une clé est déjà rangée pour ce marqueur (autre onglet) : rend la clé retenue.
  claim(marker: string, key: CryptoKey): Promise<CryptoKey>;
  clear(): Promise<void>;
}

function request<T>(req: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

export function indexedDbKeyStore(factory: IDBFactory | undefined = globalThis.indexedDB): KeyStore {
  const open = () => {
    const req = factory!.open(KEY_DB, 1);
    req.onupgradeneeded = () => req.result.createObjectStore(KEY_STORE);
    return request(req);
  };
  // Une transaction par opération, base refermée aussitôt (rien ne bloque un effacement).
  const run = async <T>(
    mode: IDBTransactionMode,
    body: (store: IDBObjectStore) => Promise<T>,
  ): Promise<T> => {
    const db = await open();
    try {
      const tx = db.transaction(KEY_STORE, mode);
      const done = new Promise<void>((resolve, reject) => {
        tx.oncomplete = () => resolve();
        tx.onerror = tx.onabort = () => reject(tx.error);
      });
      done.catch(() => undefined); // rejet relu ci-dessous, jamais « non traité » si `body` échoue avant
      const result = await body(tx.objectStore(KEY_STORE));
      await done;
      return result;
    } finally {
      db.close();
    }
  };
  const valid = (value: unknown): value is StoredKey =>
    !!value &&
    typeof (value as StoredKey).marker === "string" &&
    (value as StoredKey).key instanceof CryptoKey;
  return {
    load: async () => {
      if (!factory) return null;
      const value = await run("readonly", (store) => request(store.get(KEY_RECORD)));
      return valid(value) ? value : null;
    },
    claim: async (marker, key) => {
      if (!factory) return key;
      // Lecture et écriture dans la même transaction : deux onglets ouverts ensemble retiennent la même clé.
      return run("readwrite", async (store) => {
        const current: unknown = await request(store.get(KEY_RECORD));
        if (valid(current) && current.marker === marker) return current.key;
        store.put({ marker, key } satisfies StoredKey, KEY_RECORD);
        return key;
      });
    },
    clear: async () => {
      if (!factory) return;
      await run("readwrite", async (store) => void (await request(store.clear())));
    },
  };
}

export function canKeepOffline(permissions: string[]): boolean {
  return ["evacuation.manage", "export.emergency", "export.all"].some((p) => permissions.includes(p));
}

export function offlineMarker(cookie: string): string | null {
  const match = cookie.split(/;\s*/).find((part) => part.startsWith(`${MARKER_COOKIE}=`));
  const value = match?.slice(MARKER_COOKIE.length + 1) ?? "";
  return /^[0-9a-f]{64}$/.test(value) ? value : null;
}

export async function cacheName(marker: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(`seuil-offline:name:${marker}`),
  );
  const bytes = new Uint8Array(digest).slice(0, 16);
  return `${CACHE_PREFIX}-${CACHE_VERSION}-${Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("")}`;
}

// Clé de ce marqueur : celle d'IndexedDB si elle lui appartient, sinon une nouvelle, non extractible (l'ancienne,
// d'une autre session ou entité, est remplacée : ses copies deviennent illisibles et sont effacées par l'appelant).
async function keyFor(store: KeyStore, marker: string): Promise<CryptoKey> {
  const current = await store.load();
  if (current?.marker === marker) return current.key;
  const fresh = await crypto.subtle.generateKey({ name: "AES-GCM", length: 256 }, false, [
    "encrypt",
    "decrypt",
  ]);
  return store.claim(marker, fresh);
}

function toBase64(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes));
}

// Efface toutes les copies (sauf `keep`) et le demande aussi au service worker de /app ; sans `keep`, la clé aussi.
export async function purgeOffline(
  nav: Navigator,
  keep?: string,
  store: KeyStore = indexedDbKeyStore(),
): Promise<void> {
  nav.serviceWorker?.controller?.postMessage({ type: "clear", keep });
  if (keep === undefined) await store.clear().catch(() => undefined);
  if (typeof caches === "undefined") return;
  for (const name of await caches.keys()) {
    if (name.startsWith(CACHE_PREFIX) && name !== keep) await caches.delete(name);
  }
}

// Seul le service worker du back-office est retiré, jamais celui du kiosque de la même origine.
async function unregisterAppWorker(nav: Navigator) {
  for (const registration of await nav.serviceWorker.getRegistrations()) {
    if (new URL(registration.scope).pathname.replace(/\/$/, "") === "/app") await registration.unregister();
  }
}

// Session ou droit retiré pendant que la page est ouverte en ligne (compte désactivé, session coupée, rôle retiré).
const REVOKED = new Set([401, 403]);

async function seal(crypt: CryptoKey, data: BufferSource, aad: BufferSource) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: aad }, crypt, data);
  return { iv: toBase64(iv), sealed: new Uint8Array(sealed) };
}

// Échéance d'une copie RAPPORTÉE À L'HORLOGE DU POSTE (passe WebKit de répétition du 28/11). Le serveur donne son
// échéance `expires` et son heure de génération `generated` (X-Seuil-Generated-At), toutes deux à SON horloge : la
// durée de vie qui reste est `expires − generated`, indépendante du réglage du poste. Elle est comptée à partir de
// `askedAt`, l'heure du poste AVANT la requête (donc au plus tôt l'instant de génération) ; moins 1 s si l'heure de
// génération est tronquée à la seconde (serveur sans millisecondes). L'échéance obtenue n'est jamais plus tardive que
// celle du serveur (elle l'est plus tôt du temps de la requête) :
// un poste en avance de 9 h garde sa copie valable (elle n'est plus jugée échue à son horloge), un poste en retard ne
// la garde pas au-delà de l'échéance du serveur. Rend NaN si un en-tête manque ou est illisible (copie non gardée).
export function localDeadline(expires: string, generated: string, askedAt: number): number {
  const lifetime = Date.parse(expires) - Date.parse(generated);
  return askedAt + lifetime - (/\.\d+/.test(generated) ? 0 : 1000);
}

// Délai avant la prochaine relecture, à l'horloge du poste (même référence que les échéances rangées) : 15 min au
// plus ; plus tôt si une copie échoit avant, pour la remplacer 1 min avant son échéance. Une copie bornée à la fin de
// journée du site ne peut pas être prolongée avant minuit : quand l'échéance est à moins d'1 min (relue sans gain),
// la relecture suivante part juste APRÈS l'échéance (+250 ms), soit au début du nouveau jour du site, et se répète
// chaque seconde tant que le serveur rend encore une copie échue. L'ancienne copie reste rangée jusque-là ; elle n'est
// plus servie après son échéance (G5 PC3 : jamais au-delà de la fin de journée du site).
// Une échéance dépassée depuis plus d'1 min ne compte plus (réponse anormale du serveur) : jamais de relecture chaque
// seconde au-delà de cette minute.
export function nextDelay(deadlines: number[], now: number): number {
  const valid = deadlines.filter((d) => Number.isFinite(d) && d > now - EXPIRY_MARGIN_MS);
  if (valid.length === 0) return REFRESH_MS;
  const earliest = Math.min(...valid);
  const ahead = earliest - EXPIRY_MARGIN_MS - now;
  let delay: number;
  if (ahead > MIN_DELAY_MS) delay = ahead;
  else if (earliest > now) delay = earliest - now + AFTER_EXPIRY_MS;
  else delay = MIN_DELAY_MS; // copie reçue déjà échue : le serveur n'a pas encore changé de jour
  return Math.min(REFRESH_MS, delay);
}

type RefreshResult = { allowed: boolean; deadlines: number[] };

// `allowed` vaut false si la session n'a plus le droit : la copie doit alors être effacée. `deadlines` : échéances
// (horloge du poste) des copies REÇUES à cette relecture, même déjà échues (copie de 23:59:59 relue après l'échéance
// mais avant minuit au serveur) : la relecture suivante est alors replanifiée dans 1 s, pas dans 15 min.
async function refresh(fetcher: typeof fetch, marker: string, store: KeyStore): Promise<RefreshResult> {
  const response = await fetcher("/app/emergency", {
    headers: { Accept: "application/json" },
    credentials: "same-origin",
  });
  // Session refusée, ou redirigée vers la connexion (302 suivie : page HTML au lieu de JSON) : tout est effacé.
  if (REVOKED.has(response.status) || response.redirected) return { allowed: false, deadlines: [] };
  if (!response.ok) return { allowed: true, deadlines: await storedDeadlines(marker) };
  if (!response.headers.get("content-type")?.includes("application/json"))
    return { allowed: false, deadlines: [] };
  const data = (await response.json()) as { sites?: { public_id: string }[] };
  // Relue à chaque fois : un autre onglet a pu la ranger le premier.
  const crypt = await keyFor(store, marker);
  const cache = await caches.open(await cacheName(marker));
  const kept = new Set<string>();
  const received: number[] = [];
  for (const site of data.sites ?? []) {
    const id = encodeURIComponent(site.public_id);
    const askedAt = Date.now();
    const pdf = await fetcher(`${PDF_PATH}?site=${id}&offline=1`, { credentials: "same-origin" });
    // 401 ou redirection : la session est perdue, tout est effacé. 403 sur un seul site : seule sa copie disparaît
    // (elle n'est pas gardée, la boucle de purge ci-dessous la retire).
    if (pdf.status === 401 || pdf.redirected) return { allowed: false, deadlines: [] };
    if (!pdf.ok || !pdf.headers.get("content-type")?.includes("application/pdf")) continue;
    // Seule l'échéance reste en clair (purge sans la clé) ; elle est authentifiée (AAD) avec le marqueur : la prolonger
    // ou changer de session rend la copie illisible. Site, entité et heure de génération sont chiffrés avec le PDF.
    // L'échéance rangée est celle du serveur RAPPORTÉE À L'HORLOGE DU POSTE (localDeadline) : la page hors ligne et la
    // purge la comparent à Date.now() sans connaître le décalage. Échéance illisible : copie non gardée.
    const deadline = localDeadline(
      pdf.headers.get("X-Seuil-Offline-Expires-At") ?? "",
      pdf.headers.get("X-Seuil-Generated-At") ?? "",
      askedAt,
    );
    if (!Number.isFinite(deadline)) continue;
    received.push(deadline);
    const expires = new Date(deadline).toISOString();
    const aad = new TextEncoder().encode(`${PDF_PATH}?site=${id}|${expires}|${marker}`);
    const meta = JSON.stringify({
      site: pdf.headers.get("X-Seuil-Site") ?? "",
      tenant: pdf.headers.get("X-Seuil-Tenant") ?? "",
      generated_at: pdf.headers.get("X-Seuil-Generated-At") ?? "",
    });
    const body = await seal(crypt, await pdf.arrayBuffer(), aad);
    const head = await seal(crypt, new TextEncoder().encode(meta), aad);
    const headers = new Headers({
      "Content-Type": "application/octet-stream",
      "X-Seuil-Offline-Expires-At": expires,
      "X-Seuil-IV": body.iv,
      "X-Seuil-Meta-IV": head.iv,
      "X-Seuil-Meta": toBase64(head.sealed),
    });
    const url = `${location.origin}${PDF_PATH}?site=${id}`;
    await cache.put(url, new Response(body.sealed, { headers }));
    kept.add(url);
  }
  // Sites qui ne sont plus servis (entité retirée, site supprimé) et copies expirées.
  for (const request of await cache.keys()) {
    const cached = await cache.match(request);
    const expiresAt = Date.parse(cached?.headers.get("X-Seuil-Offline-Expires-At") ?? "");
    if (!kept.has(request.url) || !(expiresAt > Date.now())) await cache.delete(request);
  }
  return { allowed: true, deadlines: received };
}

// Échéances des copies déjà rangées (réponse en erreur du serveur : rien n'est remplacé, la relecture se replanifie
// sur elles).
async function storedDeadlines(marker: string): Promise<number[]> {
  const cache = await caches.open(await cacheName(marker));
  const out: number[] = [];
  for (const request of await cache.keys()) {
    const cached = await cache.match(request);
    const at = Date.parse(cached?.headers.get("X-Seuil-Offline-Expires-At") ?? "");
    if (Number.isFinite(at)) out.push(at);
  }
  return out;
}

// Arrête les relectures planifiées.
export type StopOffline = () => void;

export async function setupEmergencyOffline(
  permissions: string[],
  nav: Navigator = navigator,
  fetcher: typeof fetch = fetch.bind(window),
  cookie: () => string = () => document.cookie,
  store: KeyStore = indexedDbKeyStore(),
): Promise<StopOffline | null> {
  if (!("serviceWorker" in nav)) return null;
  const marker = offlineMarker(cookie());
  if (!canKeepOffline(permissions) || !marker) {
    await purgeOffline(nav, undefined, store);
    await unregisterAppWorker(nav);
    return null;
  }
  await nav.serviceWorker.register("/app/service-worker.js", { scope: "/app" });
  await nav.serviceWorker.ready;
  // Clé d'un autre marqueur remplacée, copies des autres sessions ou entités (et des versions v1, v2) effacées.
  await keyFor(store, marker);
  await purgeOffline(nav, await cacheName(marker), store);
  // Relectures en chaîne (setTimeout) : chacune planifie la suivante d'après les échéances rangées (nextDelay). Réseau
  // coupé ou erreur : rien n'est effacé, nouvel essai dans 15 min au plus (ou à l'échéance la plus proche).
  let timer: ReturnType<typeof setTimeout> | undefined;
  let stopped = false;
  let deadlines: number[] = [];
  const tick = async (): Promise<boolean> => {
    if (offlineMarker(cookie()) !== marker) {
      // Session expirée, déconnexion ailleurs ou entité changée : plus aucune copie ni clé de cette session.
      await purgeOffline(nav, undefined, store);
      return false;
    }
    const result = await refresh(fetcher, marker, store);
    if (!result.allowed) {
      await purgeOffline(nav, undefined, store);
      return false;
    }
    deadlines = result.deadlines;
    return true;
  };
  const run = async () => {
    const more = await tick().catch(() => true);
    if (more && !stopped) timer = setTimeout(() => void run(), nextDelay(deadlines, Date.now()));
  };
  await run();
  return () => {
    stopped = true;
    clearTimeout(timer);
  };
}

// Déconnexion : copies et clé sont effacées AVANT l'envoi du formulaire (le serveur retire ensuite le marqueur).
export function bindSignOut(
  form: HTMLFormElement | null,
  nav: Navigator = navigator,
  store: KeyStore = indexedDbKeyStore(),
): void {
  form?.addEventListener("submit", (event) => {
    if (form.dataset.purged) return;
    event.preventDefault();
    void purgeOffline(nav, undefined, store)
      .catch(() => undefined)
      .finally(() => {
        form.dataset.purged = "1";
        form.requestSubmit();
      });
  });
}
