// Exigences couvertes : V2-18 E5 et A2 (jamais de changement de version pendant un visiteur), M16 (échec de chargement :
// ancienne version gardée, nouvel essai après 60 s) ; points B1, M1 et M3 de la revue de code du lot 4 (tablette).
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createPinia, setActivePinia } from "pinia";
import { RELEASE_REST_SECONDS, RELEASE_RETRY_SECONDS, useKioskStore } from "./kiosk";
import type { KioskContext } from "@/kiosk/types";

const context = (version: string, title: string): KioskContext =>
  ({
    kiosk: { public_id: "k1", name: "Tablette hall" },
    site: { public_id: "s1", name: "Siège", time_zone: "Europe/Zurich" },
    tenants: [
      {
        public_id: "acme",
        name: title,
        colors: null,
        locales: ["fr", "de"],
        default_locale: "fr",
        visitor_types: [],
        release: { id: `r-${version}`, sha: version.padEnd(16, "0") },
      },
    ],
    locale: "fr",
    config_version: version,
  }) as KioskContext;

// Réponse de /kiosk/state contrôlée par le test : resolve() la libère quand le test le décide.
function deferredState(next: KioskContext) {
  let resolve!: () => void;
  const gate = new Promise<void>((r) => (resolve = r));
  const fetchMock = vi.fn(async () => {
    await gate;
    return new Response(JSON.stringify(next), { status: 200 });
  });
  vi.stubGlobal("fetch", fetchMock);
  return { fetchMock, release: resolve };
}

const flush = () => new Promise((r) => setTimeout(r, 0));

describe("tablette : nouvelle version appliquée seulement au repos (V2-18)", () => {
  let store: ReturnType<typeof useKioskStore>;
  let now: number;
  beforeEach(() => {
    setActivePinia(createPinia());
    store = useKioskStore();
    store.registerScreens(["welcome", "identity", "summary"]);
    store.boot(context("v1", "Acme v1"));
    now = Date.now();
    store.lastActivityAt = now - RELEASE_REST_SECONDS * 1000 - 1;
  });
  afterEach(() => vi.unstubAllGlobals());

  it("n'applique pas une version tant que la tablette n'est pas au repos (toucher récent, visiteur en cours)", async () => {
    const { fetchMock, release } = deferredState(context("v2", "Acme v2"));
    store.lastActivityAt = Date.now();
    store.configChanged("v2");
    store.screen = "identity";
    store.lastActivityAt = 0;
    store.applyIfAtRest();
    release();
    await flush();
    expect(fetchMock).not.toHaveBeenCalled();
    expect(store.inJourney).toBe(true);
    expect(store.context?.tenants[0].name).toBe("Acme v1");
  });

  it("applique au repos, et seulement à l'accueil sans saisie", async () => {
    const { release } = deferredState(context("v2", "Acme v2"));
    store.configChanged("v2");
    release();
    await flush();
    await flush();
    expect(store.context?.tenants[0].name).toBe("Acme v2");
    expect(store.configStale).toBe(false);
  });

  it("B1 : un visiteur qui touche PENDANT le chargement garde l'ancienne version ; elle s'applique au repos suivant", async () => {
    const { release } = deferredState(context("v2", "Acme v2"));
    store.configChanged("v2"); // chargement lancé au repos
    store.touch(); // le visiteur touche « J'ai un rendez-vous »
    store.screen = "identity";
    release();
    await flush();
    await flush();
    expect(store.context?.tenants[0].name).toBe("Acme v1");
    expect(store.configStale).toBe(true);
    store.screen = "welcome";
    store.lastActivityAt = Date.now() - RELEASE_REST_SECONDS * 1000 - 1;
    store.applyIfAtRest();
    await flush();
    await flush();
    expect(store.context?.tenants[0].name).toBe("Acme v2");
  });

  it("M1 : un seul chargement à la fois, même appelé chaque seconde pendant un chargement lent", async () => {
    const { fetchMock, release } = deferredState(context("v2", "Acme v2"));
    store.configChanged("v2");
    for (let i = 1; i <= 5; i += 1) store.applyIfAtRest(Date.now() + i * 1000);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    release();
    await flush();
    await flush();
  });

  it("M16 : réseau coupé ou fichier en échec : ancienne version gardée, nouvel essai après 60 s seulement", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response(JSON.stringify(context("v2", "Acme v2")), { status: 200 })),
    );
    vi.stubGlobal(
      "Image",
      class {
        onerror: (() => void) | null = null;
        onload: (() => void) | null = null;
        set src(_url: string) {
          setTimeout(() => this.onerror?.(), 0);
        }
      },
    );
    const withLogo = context("v2", "Acme v2");
    withLogo.tenants[0].theme = { colors: {}, texts: {}, assets: { logo: "/kiosk/theme/asset?kind=logo" } };
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response(JSON.stringify(withLogo), { status: 200 })),
    );
    store.configChanged("v2");
    await flush();
    await flush();
    await flush();
    expect(store.context?.tenants[0].name).toBe("Acme v1");
    expect(store.failedVersion).toBe("v2");
    const fetchMock = vi.fn(async () => new Response(JSON.stringify(withLogo), { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    store.applyIfAtRest(Date.now() + 30_000);
    expect(fetchMock).not.toHaveBeenCalled();
    store.applyIfAtRest(Date.now() + RELEASE_RETRY_SECONDS * 1000 + 1000);
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it("envoie au serveur la version que voit le visiteur (en-tête X-Seuil-Release)", async () => {
    const { defaultHeaders } = await import("@/lib/api");
    expect(defaultHeaders["X-Seuil-Release"]).toBe("r-v1");
  });
});

// Décision d'Axionyx (02/12 20h08) : un refus du serveur dû à un parcours changé ne relit JAMAIS la configuration en
// plein parcours ; retour à l'accueil avec la phrase, puis la nouvelle version s'applique à l'accueil.
describe("refus dû à un parcours changé (V2-18 E5)", () => {
  beforeEach(() => setActivePinia(createPinia()));
  afterEach(() => vi.unstubAllGlobals());

  it("ne change rien pendant le parcours ; accueil + phrase ; version appliquée à l'accueil, boutons rendus", async () => {
    const store = useKioskStore();
    store.registerScreens(["welcome", "identity", "host", "summary"]);
    const v1 = context("v1", "Acme v1");
    v1.tenants[0].visitor_types = [
      {
        public_id: "t1",
        key: "delivery",
        name_i18n: { fr: "Livreur" },
        flow: ["identity", "summary"],
        fields: [],
      },
    ] as never;
    store.boot(v1);
    store.setLocale("de"); // recontrôle 20h31 : le visiteur a choisi l'allemand
    store.chooseAction("unannounced");
    const seen: string[] = [];
    let stateCalls = 0;
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string) => {
        seen.push(`${store.screen}:${store.context?.tenants[0].name}`);
        if (String(url).includes("/kiosk/state")) {
          stateCalls += 1;
          expect(store.screen).toBe("welcome"); // jamais relu pendant le parcours
          return new Response(JSON.stringify(context("v2", "Acme v2")), { status: 200 });
        }
        return new Response(JSON.stringify({ error: "invalid", fields: { safety: "required" } }), {
          status: 422,
        });
      }),
    );
    store.screen = "summary";
    const nameBefore = store.context?.tenants[0].name;
    await store.submit();
    expect(nameBefore).toBe("Acme v1");
    expect(store.screen).toBe("welcome");
    expect(store.updatedNotice).toBe(true);
    expect(store.updating).toBe(true);
    await flush();
    await flush();
    expect(stateCalls).toBe(1);
    expect(store.context?.tenants[0].name).toBe("Acme v2");
    expect(store.updating).toBe(false);
    // Même langue à l'écran et au serveur : le visiteur recommence en allemand, l'arrivée part en allemand.
    expect(store.locale).toBe("de");
    store.home();
    expect(store.updatedNotice).toBe(false);
  });

  // Revue f4 (02/12 22h53) : l'application immédiate après le refus respecte aussi un panneau ouvert sur l'accueil.
  it("après le refus, un panneau ouvert à l'accueil pendant le chargement bloque l'application ; version gardée en attente", async () => {
    const store = useKioskStore();
    store.registerScreens(["welcome", "identity", "summary"]);
    const v1 = context("v1", "Acme v1");
    v1.tenants[0].visitor_types = [
      {
        public_id: "t1",
        key: "delivery",
        name_i18n: { fr: "Livreur" },
        flow: ["identity", "summary"],
        fields: [],
      },
    ] as never;
    store.boot(v1);
    store.chooseAction("unannounced");
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string) => {
        if (String(url).includes("/kiosk/state")) {
          store.panelOpened(); // le visiteur suivant ouvre « Confidentialité » pendant le chargement
          return new Response(JSON.stringify(context("v2", "Acme v2")), { status: 200 });
        }
        return new Response(JSON.stringify({ error: "invalid", fields: { safety: "required" } }), {
          status: 422,
        });
      }),
    );
    store.screen = "summary";
    await store.submit();
    await flush();
    await flush();
    expect(store.screen).toBe("welcome");
    expect(store.context?.tenants[0].name).toBe("Acme v1");
    expect(store.configStale).toBe(true);
  });
});

// Contrôle de code m1 : un panneau ouvert sur l'accueil (QR vers le téléphone) n'est pas « au repos ».
describe("panneau ouvert sur l'accueil (m1)", () => {
  beforeEach(() => setActivePinia(createPinia()));
  afterEach(() => vi.unstubAllGlobals());

  it("n'applique pas pendant la lecture d'un panneau ; applique une fois refermé", async () => {
    const store = useKioskStore();
    store.registerScreens(["welcome"]);
    store.boot(context("v1", "Acme v1"));
    store.lastActivityAt = Date.now() - RELEASE_REST_SECONDS * 1000 - 1;
    const { fetchMock, release } = deferredState(context("v2", "Acme v2"));
    store.panelOpened();
    store.configChanged("v2");
    store.applyIfAtRest();
    expect(fetchMock).not.toHaveBeenCalled();
    store.panelClosed();
    store.panelClosed(); // une fermeture de trop ne rend jamais le compteur négatif
    expect(store.openPanels).toBe(0);
    store.applyIfAtRest();
    release();
    await flush();
    await flush();
    expect(store.context?.tenants[0].name).toBe("Acme v2");
  });
});

// Contrôle de code m2 : une tablette sans version publiée le dit au serveur (« none »), pour qu'un parcours commencé
// avant la toute première publication ne soit pas validé sur elle.
describe("en-tête de version sans version publiée (m2)", () => {
  beforeEach(() => setActivePinia(createPinia()));

  it("envoie « none » une fois l'entité choisie, l'identifiant de la version sinon", async () => {
    const { defaultHeaders } = await import("@/lib/api");
    const store = useKioskStore();
    const ctx = context("v1", "Acme v1");
    delete (ctx.tenants[0] as { release?: unknown }).release;
    store.boot(ctx);
    expect(defaultHeaders["X-Seuil-Release"]).toBe("none");
    store.boot(context("v2", "Acme v2"));
    expect(defaultHeaders["X-Seuil-Release"]).toBe("r-v2");
  });
});
