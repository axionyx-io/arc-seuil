import { afterEach, describe, expect, it, vi } from "vitest";
import { mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import App from "./App.vue";
import { INACTIVITY_SECONDS, useKioskStore } from "@/kiosk/stores/kiosk";
import { SCREENS } from "@/kiosk/screens";
import { createAppI18n } from "@/lib/i18n";
import type { KioskContext } from "@/kiosk/types";

const context: KioskContext = {
  kiosk: { public_id: "k", name: "Tablette" },
  site: { public_id: "s", name: "Siège", time_zone: "Europe/Zurich" },
  tenants: [
    {
      public_id: "acme",
      name: "Acme SA",
      colors: null,
      locales: ["fr", "de"],
      default_locale: "fr",
      visitor_types: [
        {
          public_id: "t",
          key: "visitor",
          name_i18n: { fr: "Visiteur" },
          flow: ["identity", "host", "summary"],
          fields: [],
        },
      ],
    },
  ],
  locale: "fr",
};

function boot() {
  setActivePinia(createPinia());
  const store = useKioskStore();
  store.registerScreens(Object.keys(SCREENS));
  store.boot(context);
  return store;
}

describe("kiosque : effacement (KIO-08) et réseau coupé (KIO-15)", () => {
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  // V2-5 : 5 min d'inactivité (60 s avant la V2, KIO-08 révisée).
  it("revient à l'accueil après 5 min d'inactivité en effaçant toute la saisie, sans rien laisser dans le stockage", async () => {
    vi.useFakeTimers();
    vi.stubGlobal(
      "fetch",
      vi.fn().mockImplementation(async () => new Response("{}", { status: 200 })),
    );
    const store = boot();
    const initial = JSON.parse(JSON.stringify(store.$state));
    store.setLocale("de");
    store.chooseAction("unannounced");
    store.setValue("last_name", "Curie");
    store.chooseHost({ id: "jeton", name: "David Favre" });
    store.sign("data:image/png;base64,AAAA");
    store.participants = 12;
    mount(App, { global: { plugins: [createAppI18n("fr")] } });
    expect(INACTIVITY_SECONDS).toBe(300);
    vi.advanceTimersByTime(INACTIVITY_SECONDS * 1000 - 2000);
    expect(store.screen).toBe("identity");
    vi.advanceTimersByTime(3000);
    const after = JSON.parse(JSON.stringify(store.$state));
    expect({ ...after, lastActivityAt: 0, epoch: 0 }).toEqual({ ...initial, lastActivityAt: 0, epoch: 0 });
    expect([localStorage.length, sessionStorage.length]).toEqual([0, 0]);
  });

  it("compte le dernier geste (toucher, défilement, clavier) partout sur la page, même sans action du parcours", async () => {
    vi.useFakeTimers();
    vi.stubGlobal(
      "fetch",
      vi.fn().mockImplementation(async () => new Response("{}", { status: 200 })),
    );
    const store = boot();
    store.chooseAction("unannounced");
    store.setValue("last_name", "Curie");
    mount(App, { global: { plugins: [createAppI18n("fr")] }, attachTo: document.body });
    for (const type of ["pointerdown", "touchstart", "wheel", "keydown", "scroll"]) {
      vi.advanceTimersByTime(240_000);
      document.dispatchEvent(new Event(type, { bubbles: true }));
    }
    vi.advanceTimersByTime(INACTIVITY_SECONDS * 1000 - 2000);
    expect(store.values).toEqual({ last_name: "Curie" });
    vi.advanceTimersByTime(3000);
    expect(store.values).toEqual({});
  });

  // Contrôle de code m7 : dans la tablette simulée du Studio, c'est l'éditeur qui choisit l'écran ; aucun retour
  // automatique à l'accueil au bout de 60 s.
  it("tablette simulée (design) : reste sur l'écran choisi par l'éditeur, même après l'inactivité", async () => {
    vi.useFakeTimers();
    vi.stubGlobal(
      "fetch",
      vi.fn().mockImplementation(async () => new Response("{}", { status: 200 })),
    );
    setActivePinia(createPinia());
    const store = useKioskStore();
    store.registerScreens(Object.keys(SCREENS));
    store.boot({
      ...context,
      preview: { visitor_type: null, expires_at: "2099-01-01T00:00:00Z", design: true },
    });
    store.chooseAction("unannounced");
    mount(App, { global: { plugins: [createAppI18n("fr")] } });
    vi.advanceTimersByTime(INACTIVITY_SECONDS * 1000 * 3);
    expect(store.screen).toBe("identity");
  });

  it("affiche la consigne hors ligne, efface la saisie, puis revient à l'accueil au retour du réseau", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn().mockImplementation(async () => new Response("{}", { status: 200 })),
    );
    const store = boot();
    store.chooseAction("unannounced");
    store.setValue("last_name", "Curie");
    const wrapper = mount(App, { global: { plugins: [createAppI18n("fr")] } });
    window.dispatchEvent(new Event("offline"));
    await wrapper.vm.$nextTick();
    expect(wrapper.find("[data-testid=offline]").text()).toBe("Adressez-vous à l'accueil.");
    expect(store.values).toEqual({});
    window.dispatchEvent(new Event("online"));
    await vi.waitFor(() => expect(store.online).toBe(true));
    await wrapper.vm.$nextTick();
    expect(wrapper.find("[data-testid=action-choice]").exists()).toBe(true);
  });

  it("n'utilise jamais localStorage ni sessionStorage dans le code du kiosque (§8.3)", () => {
    const sources = import.meta.glob("./**/*.{ts,vue}", {
      query: "?raw",
      import: "default",
      eager: true,
    }) as Record<string, string>;
    const offenders = Object.entries(sources)
      .filter(([path]) => !path.endsWith(".spec.ts"))
      .filter(([, code]) => /\b(localStorage|sessionStorage|indexedDB)\b/.test(code.replace(/\/\/.*$/gm, "")))
      .map(([path]) => path);
    expect(offenders).toEqual([]);
  });
});
