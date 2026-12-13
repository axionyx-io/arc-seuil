import { afterEach, describe, expect, it, vi } from "vitest";
import {
  bindSignOut,
  cacheName,
  canKeepOffline,
  EXPIRY_MARGIN_MS,
  localDeadline,
  nextDelay,
  offlineMarker,
  purgeOffline,
  REFRESH_MS,
  setupEmergencyOffline,
  type KeyStore,
  type StoredKey,
} from "@/lib/emergency_offline";

// Exigences couvertes : URG-05, DISP-03, Q-L2-9, SECU-02 (GO d'Axionyx du 28/11 12h1x).

// Caches en mémoire (CacheStorage n'existe pas dans jsdom).
function memoryCaches() {
  const store = new Map<string, Map<string, Response>>();
  const open = async (name: string) => {
    if (!store.has(name)) store.set(name, new Map());
    const entries = store.get(name)!;
    return {
      put: async (url: string, response: Response) => void entries.set(url, response),
      keys: async () => [...entries.keys()].map((url) => new Request(url)),
      match: async (request: Request) => entries.get(request.url)?.clone(),
      delete: async (request: Request) => entries.delete(request.url),
    };
  };
  return {
    store,
    open,
    keys: async () => [...store.keys()],
    delete: async (name: string) => store.delete(name),
  };
}

// Magasin de clé en mémoire (IndexedDB n'existe pas dans jsdom) : même contrat que celui d'IndexedDB.
function memoryKeys(initial: StoredKey | null = null) {
  let record = initial;
  const store: KeyStore & { record: () => StoredKey | null } = {
    record: () => record,
    load: async () => record,
    claim: async (marker, key) => {
      if (record?.marker === marker) return record.key;
      record = { marker, key };
      return key;
    },
    clear: async () => {
      record = null;
    },
  };
  return store;
}

const MARKER = "a".repeat(64);
const OTHER = "b".repeat(64);
const PDF = "%PDF-1.7 Marie Curie";
const cookieOf = (marker: string) => () => `x=1; seuil_offline_id=${marker}; y=2`;

function fetcher(sites: string[], expires = new Date(Date.now() + 3600_000).toISOString()): typeof fetch {
  return vi.fn(async (url: string | URL | Request) =>
    url === "/app/emergency"
      ? new Response(JSON.stringify({ sites: sites.map((public_id) => ({ public_id })) }), {
          status: 200,
          headers: { "Content-Type": "application/json; charset=utf-8" },
        })
      : new Response(PDF, {
          status: 200,
          headers: {
            "Content-Type": "application/pdf",
            "X-Seuil-Generated-At": new Date().toISOString(),
            "X-Seuil-Offline-Expires-At": expires,
            "X-Seuil-Site": "Hall",
          },
        }),
  ) as unknown as typeof fetch;
}

function navigatorWith(scopes: string[] = []) {
  const unregister = vi.fn(async () => true);
  const postMessage = vi.fn();
  const register = vi.fn(async () => ({}));
  const nav = {
    serviceWorker: {
      register,
      ready: Promise.resolve({}),
      controller: { postMessage },
      getRegistrations: async () => scopes.map((scope) => ({ scope, unregister })),
    },
  } as unknown as Navigator;
  return { nav, unregister, postMessage, register };
}

const b64 = (value: string | null) => Uint8Array.from(atob(value ?? ""), (c) => c.charCodeAt(0));

async function open(key: CryptoKey, url: string, response: Response, marker: string) {
  const u = new URL(url);
  const aad = new TextEncoder().encode(
    `${u.pathname}${u.search}|${response.headers.get("X-Seuil-Offline-Expires-At")}|${marker}`,
  );
  const body = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: b64(response.headers.get("X-Seuil-IV")), additionalData: aad },
    key,
    await response.clone().arrayBuffer(),
  );
  return new TextDecoder().decode(body);
}

// Serveur dont l'horloge diffère de celle du poste : `serverNow()` donne son heure, `expiresFor(now)` son échéance.
function skewedFetcher(serverNow: () => number, expiresFor: (now: number) => number): typeof fetch {
  return vi.fn(async (url: string | URL | Request) => {
    if (url === "/app/emergency")
      return new Response(JSON.stringify({ sites: [{ public_id: "s1" }] }), {
        status: 200,
        headers: { "Content-Type": "application/json; charset=utf-8" },
      });
    const now = serverNow();
    return new Response(PDF, {
      status: 200,
      headers: {
        "Content-Type": "application/pdf",
        "X-Seuil-Generated-At": new Date(now).toISOString(),
        "X-Seuil-Offline-Expires-At": new Date(expiresFor(now)).toISOString(),
      },
    });
  }) as unknown as typeof fetch;
}

// Échéances rangées (horloge du poste) de toutes les copies.
function storedDeadlines(caches: ReturnType<typeof memoryCaches>): number[] {
  return [...caches.store.values()].flatMap((entries) =>
    [...entries.values()].map((r) => Date.parse(r.headers.get("X-Seuil-Offline-Expires-At") ?? "")),
  );
}

// Attend, en temps RÉEL (WebCrypto tourne hors de l'horloge simulée, en un temps variable), que la relecture en cours
// soit finie : la chaîne a replanifié sa relecture suivante (une minuterie simulée en attente). Sans cette attente, une
// relecture plus lente que quelques tours de boucle finissait après le relevé suivant, voire planifiait sa suivante
// depuis une horloge déjà avancée : un relevé sur deux environ voyait 1,5 s sans copie (règle 8, constat de L, 28/11).
async function settleChain() {
  for (let i = 0; i < 100_000; i++) {
    if (vi.getTimerCount() > 0) return;
    await new Promise((resolve) => setImmediate(resolve));
  }
  throw new Error("relecture jamais terminée");
}

const HOUR = 3600_000;

afterEach(() => {
  vi.unstubAllGlobals();
  vi.useRealTimers();
});

describe("liste d'urgence hors ligne (URG-05, Q-L2-9, G5 PC3)", () => {
  it("n'est gardée que pour evacuation.manage, export.emergency ou export.all", () => {
    expect(canKeepOffline(["evacuation.manage"])).toBe(true);
    expect(canKeepOffline(["export.emergency"])).toBe(true);
    expect(canKeepOffline(["export.all"])).toBe(true);
    expect(canKeepOffline(["presence.read_own", "visits.read_own"])).toBe(false);
  });

  it("ne lit qu'un marqueur de session bien formé, jamais l'ancienne clé", () => {
    expect(offlineMarker(`a=1; seuil_offline_id=${MARKER}; b=2`)).toBe(MARKER);
    expect(offlineMarker(`seuil_offline_key=${MARKER}`)).toBeNull();
    expect(offlineMarker("seuil_offline_id=")).toBeNull();
    expect(offlineMarker("seuil_offline_id=<script>")).toBeNull();
    expect(offlineMarker("")).toBeNull();
  });

  it("efface copies et clé et ne retire que le service worker de /app pour un rôle non autorisé", async () => {
    const caches = memoryCaches();
    caches.store.set("seuil-emergency-v3-x", new Map());
    caches.store.set("seuil-kiosk-v1", new Map());
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys({ marker: MARKER, key: {} as CryptoKey });
    const { nav, unregister, postMessage } = navigatorWith([
      "https://seuil.example/app",
      "https://seuil.example/kiosk/",
    ]);
    expect(await setupEmergencyOffline(["visits.read_own"], nav, vi.fn(), cookieOf(MARKER), keys)).toBeNull();
    expect([...caches.store.keys()]).toEqual(["seuil-kiosk-v1"]);
    expect(keys.record()).toBeNull();
    expect(postMessage).toHaveBeenCalledWith({ type: "clear", keep: undefined });
    expect(unregister).toHaveBeenCalledTimes(1); // celui du kiosque reste
  });

  it("ne garde rien sans marqueur de session, même pour un rôle autorisé ni avec l'ancienne clé du lot 2", async () => {
    const caches = memoryCaches();
    caches.store.set("seuil-emergency-v2-old", new Map());
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys({ marker: MARKER, key: {} as CryptoKey });
    const { nav, register } = navigatorWith();
    expect(
      await setupEmergencyOffline(
        ["evacuation.manage"],
        nav,
        vi.fn(),
        () => `seuil_offline_key=${MARKER}`,
        keys,
      ),
    ).toBeNull();
    expect(caches.store.size).toBe(0);
    expect(keys.record()).toBeNull();
    expect(register).not.toHaveBeenCalled();
  });

  it("chiffre chaque PDF avec une clé générée par la page, non extractible, rattachée au marqueur", async () => {
    const caches = memoryCaches();
    caches.store.set("seuil-emergency-v2-autre-session", new Map());
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys();
    const { nav, register } = navigatorWith();
    const timer = await setupEmergencyOffline(
      ["evacuation.manage"],
      nav,
      fetcher(["s1", "s2"]),
      cookieOf(MARKER),
      keys,
    );
    timer?.();
    expect(register).toHaveBeenCalledWith("/app/service-worker.js", { scope: "/app" });
    const stored = keys.record()!;
    expect(stored.marker).toBe(MARKER);
    expect(stored.key.extractable).toBe(false);
    expect(stored.key.algorithm.name).toBe("AES-GCM");
    await expect(crypto.subtle.exportKey("raw", stored.key)).rejects.toThrow();
    await expect(crypto.subtle.exportKey("jwk", stored.key)).rejects.toThrow();
    const name = await cacheName(MARKER);
    expect(name).toMatch(/^seuil-emergency-v3-[0-9a-f]{32}$/);
    expect([...caches.store.keys()]).toEqual([name]);
    const entries = caches.store.get(name)!;
    expect([...entries.keys()].map((url) => new URL(url).search)).toEqual(["?site=s1", "?site=s2"]);
    const [url, response] = [...entries.entries()][0];
    expect(await response.clone().text()).not.toContain("Marie Curie"); // chiffré
    expect(response.headers.get("X-Seuil-Site")).toBeNull(); // site, entité, heure : chiffrés avec le PDF
    expect(response.headers.get("X-Seuil-Meta")).not.toContain("Hall");
    expect(await open(stored.key, url, response, MARKER)).toBe(PDF);
    // L'échéance et le marqueur sont authentifiés (AAD) : un autre marqueur n'ouvre rien.
    await expect(open(stored.key, url, response, OTHER)).rejects.toThrow();

    // Même marqueur : même clé (reprise après rechargement) ; site retiré et copie expirée effacés.
    const again = await setupEmergencyOffline(
      ["evacuation.manage"],
      nav,
      fetcher(["s1"], new Date(Date.now() - 1000).toISOString()),
      cookieOf(MARKER),
      keys,
    );
    again?.();
    expect(keys.record()!.key).toBe(stored.key);
    expect(caches.store.get(name)!.size).toBe(0);
  });

  it("remplace la clé et efface les copies d'un autre marqueur (autre session, autre entité)", async () => {
    const caches = memoryCaches();
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys();
    const { nav } = navigatorWith();
    const first = await setupEmergencyOffline(
      ["evacuation.manage"],
      nav,
      fetcher(["s1"]),
      cookieOf(MARKER),
      keys,
    );
    first?.();
    const old = keys.record()!.key;
    const second = await setupEmergencyOffline(
      ["evacuation.manage"],
      nav,
      fetcher(["s1"]),
      cookieOf(OTHER),
      keys,
    );
    second?.();
    expect(keys.record()!.marker).toBe(OTHER);
    expect(keys.record()!.key).not.toBe(old);
    expect([...caches.store.keys()]).toEqual([await cacheName(OTHER)]);
  });

  it("efface copie et clé dès que le marqueur disparaît ou change (expiration, déconnexion, autre entité)", async () => {
    vi.useFakeTimers();
    const caches = memoryCaches();
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys();
    const { nav } = navigatorWith();
    let cookie = `seuil_offline_id=${MARKER}`;
    await setupEmergencyOffline(["evacuation.manage"], nav, fetcher(["s1"]), () => cookie, keys);
    expect(caches.store.size).toBe(1);
    cookie = `seuil_offline_id=${OTHER}`;
    await vi.advanceTimersByTimeAsync(REFRESH_MS);
    expect(caches.store.size).toBe(0);
    expect(keys.record()).toBeNull();
  });

  it("efface copie et clé si la session est refusée (401/403) pendant que la page est ouverte", async () => {
    const caches = memoryCaches();
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys();
    const { nav } = navigatorWith();
    const first = await setupEmergencyOffline(
      ["evacuation.manage"],
      nav,
      fetcher(["s1"]),
      cookieOf(MARKER),
      keys,
    );
    first?.();
    expect(caches.store.size).toBe(1);
    const revoked = vi.fn(async () => new Response("", { status: 401 })) as unknown as typeof fetch;
    const timer = await setupEmergencyOffline(["evacuation.manage"], nav, revoked, cookieOf(MARKER), keys);
    timer?.();
    expect(caches.store.size).toBe(0);
    expect(keys.record()).toBeNull();
  });

  it("efface tout sur une réponse HTML (redirection vers la connexion), seulement le site refusé sur un 403", async () => {
    const caches = memoryCaches();
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys();
    const { nav } = navigatorWith();
    const cookie = cookieOf(MARKER);
    const first = await setupEmergencyOffline(
      ["evacuation.manage"],
      nav,
      fetcher(["s1", "s2"]),
      cookie,
      keys,
    );
    first?.();
    const name = await cacheName(MARKER);
    expect(caches.store.get(name)!.size).toBe(2);
    const ok = fetcher(["s1", "s2"]);
    const partial = vi.fn(async (url: string) =>
      url.includes("site=s2") ? new Response("", { status: 403 }) : ok(url),
    ) as unknown as typeof fetch;
    const second = await setupEmergencyOffline(["evacuation.manage"], nav, partial, cookie, keys);
    second?.();
    expect([...caches.store.get(name)!.keys()].map((url) => new URL(url).search)).toEqual(["?site=s1"]);
    const login = vi.fn(
      async () =>
        new Response("<html>connexion</html>", { status: 200, headers: { "Content-Type": "text/html" } }),
    ) as unknown as typeof fetch;
    const third = await setupEmergencyOffline(["evacuation.manage"], nav, login, cookie, keys);
    third?.();
    expect(caches.store.size).toBe(0);
    expect(keys.record()).toBeNull();
  });

  it("garde la copie demandée et sa clé sur purge ciblée ; efface la clé sur purge complète", async () => {
    const caches = memoryCaches();
    caches.store.set("seuil-emergency-v3-a", new Map());
    caches.store.set("seuil-emergency-v3-b", new Map());
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys({ marker: MARKER, key: {} as CryptoKey });
    const { nav, postMessage } = navigatorWith();
    await purgeOffline(nav, "seuil-emergency-v3-a", keys);
    expect([...caches.store.keys()]).toEqual(["seuil-emergency-v3-a"]);
    expect(keys.record()).not.toBeNull();
    expect(postMessage).toHaveBeenCalledWith({ type: "clear", keep: "seuil-emergency-v3-a" });
    await purgeOffline(nav, undefined, keys);
    expect(caches.store.size).toBe(0);
    expect(keys.record()).toBeNull();
  });

  it("efface copies et clé avant l'envoi du formulaire de déconnexion", async () => {
    const caches = memoryCaches();
    caches.store.set("seuil-emergency-v3-a", new Map());
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys({ marker: MARKER, key: {} as CryptoKey });
    const { nav } = navigatorWith();
    const form = document.createElement("form");
    const submitted = new Promise<void>((resolve) => {
      form.requestSubmit = () => resolve();
    });
    bindSignOut(form, nav, keys);
    form.dispatchEvent(new Event("submit", { cancelable: true }));
    await submitted;
    expect(caches.store.size).toBe(0);
    expect(keys.record()).toBeNull();
  });

  // Horloge du poste décalée (passe WebKit de répétition du 28/11) : l'échéance est jugée à l'heure du SERVEUR.
  it("garde une copie valable sur un poste en avance de 9 h (échéance rapportée à l'horloge du poste)", async () => {
    const caches = memoryCaches();
    vi.stubGlobal("caches", caches);
    const keys = memoryKeys();
    const before = Date.now();
    const stop = await setupEmergencyOffline(
      ["evacuation.manage"],
      navigatorWith().nav,
      skewedFetcher(
        () => Date.now() - 9 * HOUR,
        (now) => now + HOUR,
      ),
      cookieOf(MARKER),
      keys,
    );
    stop?.();
    const after = Date.now();
    const [deadline] = storedDeadlines(caches);
    expect(storedDeadlines(caches)).toHaveLength(1);
    expect(deadline).toBeGreaterThanOrEqual(before + HOUR); // et non « déjà échue »
    expect(deadline).toBeLessThanOrEqual(after + HOUR);
    // Toujours déchiffrable : l'échéance rangée est celle de l'AAD.
    const [[url, response]] = [...caches.store.get(await cacheName(MARKER))!.entries()];
    expect(await open(keys.record()!.key, url, response, MARKER)).toBe(PDF);
  });

  it("ne garde pas une copie au-delà de l'échéance du serveur sur un poste en retard de 9 h", async () => {
    const caches = memoryCaches();
    vi.stubGlobal("caches", caches);
    const before = Date.now();
    const stop = await setupEmergencyOffline(
      ["evacuation.manage"],
      navigatorWith().nav,
      skewedFetcher(
        () => Date.now() + 9 * HOUR,
        (now) => now + HOUR,
      ),
      cookieOf(MARKER),
      memoryKeys(),
    );
    stop?.();
    const [deadline] = storedDeadlines(caches);
    expect(deadline).toBeGreaterThanOrEqual(before + HOUR);
    expect(deadline).toBeLessThanOrEqual(Date.now() + HOUR); // et non « maintenant + 10 h »
  });

  it("calcule l'échéance à partir de la durée de vie donnée par le serveur, 1 s de marge si l'heure est tronquée", () => {
    expect(localDeadline("2026-11-28T20:00:00+01:00", "2026-11-28T12:00:00+01:00", 1_000_000)).toBe(
      1_000_000 + 8 * HOUR - 1000,
    );
    expect(localDeadline("", "2026-11-28T12:00:00+01:00", 0)).toBeNaN();
    expect(localDeadline("2026-11-28T20:00:00+01:00", "", 0)).toBeNaN();
    // Heure de génération en millisecondes : aucune marge de troncature.
    expect(localDeadline("2026-11-28T20:00:00.000+01:00", "2026-11-28T12:00:00.000+01:00", 0)).toBe(8 * HOUR);
  });

  it("relit 1 min avant l'échéance la plus proche, juste après si elle ne peut plus être prolongée, 15 min au plus", () => {
    const now = 10_000_000;
    expect(nextDelay([], now)).toBe(REFRESH_MS);
    expect(nextDelay([now + 8 * HOUR], now)).toBe(REFRESH_MS);
    expect(nextDelay([now + 10 * 60_000, now + 8 * HOUR], now)).toBe(10 * 60_000 - EXPIRY_MARGIN_MS);
    expect(nextDelay([now + 30_000], now)).toBe(30_250); // fin de journée : juste après l'échéance
    expect(nextDelay([now - 500], now)).toBe(1000); // copie reçue déjà échue (avant minuit au serveur) : dans 1 s
    expect(nextDelay([now - 2 * EXPIRY_MARGIN_MS], now)).toBe(REFRESH_MS); // jamais chaque seconde sans fin
  });

  // Passage de minuit (heure du site) : la copie bornée à la fin de journée est remplacée par celle du nouveau jour dès
  // que le serveur la donne ; l'ancienne reste rangée jusque-là. Réseau présent : environ 250 ms sans copie valable
  // (de l'échéance de 23:59:59.999 à la copie du nouveau jour, relue 250 ms après), 1 s au plus dans ce relevé.
  it("remplace la copie de fin de journée par celle du nouveau jour au passage de minuit", async () => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout", "setInterval", "clearInterval", "Date"] });
    const start = Date.UTC(2026, 10, 28, 22, 58, 0); // 23:58:00 à Zurich
    vi.setSystemTime(start);
    const midnight = start + 120_000;
    const caches = memoryCaches();
    vi.stubGlobal("caches", caches);
    const fetch = skewedFetcher(
      () => Date.now(),
      (now) => Math.min(now + 8 * HOUR, (now < midnight ? midnight : midnight + 24 * HOUR) - 1),
    );
    const stop = await setupEmergencyOffline(
      ["evacuation.manage"],
      navigatorWith().nav,
      fetch,
      cookieOf(MARKER),
      memoryKeys(),
    );
    await settleChain();
    let without = 0;
    for (let t = 0; t < 300; t++) {
      // 23:58:00 → 00:00:30, une relecture au plus par pas de 500 ms (aucune n'est plus proche de la précédente)
      await vi.advanceTimersByTimeAsync(500);
      await settleChain();
      if (!storedDeadlines(caches).some((d) => d > Date.now())) without += 500;
    }
    stop?.();
    // Échéance 23:59:59.999, relecture 250 ms après : un seul relevé (00:00:00.000) sans copie valable.
    expect(without).toBe(500);
    expect(Math.max(...storedDeadlines(caches))).toBeGreaterThan(midnight + 7 * HOUR);
  });
});
