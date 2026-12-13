// Exigences couvertes : DISP-02, REC-02, URG-03, ADM-11, §7.5. (ordre d'Axionyx du 28/11, lot C) :
// après un échec de relecture, Sur site, Urgence et Bornes gardaient l'ANCIENNE liste sous « Réponse non reçue » sans
// dire de quand elle date. La liste gardée porte « Liste de HH:MM (heure du site, celle du serveur à la lecture), pas à
// jour » et son âge ; ses lignes sont atténuées et décrites par cette phrase (aria-describedby). Elle redevient normale à
// la relecture réussie.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount, type VueWrapper } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import type { Component } from "vue";
import Presence from "./Presence.vue";
import Emergency from "./Emergency.vue";
import Kiosks from "./Kiosks.vue";
import { createAppI18n } from "@/lib/i18n";
import { api, NetworkError } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
import type { AppContext } from "@/app/types";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));
let liveRefresh: (() => void) | null = null;
vi.mock("@/lib/cable", () => ({
  live: (_channel: unknown, refresh: () => void) => {
    liveRefresh = refresh;
    return { stop: () => undefined };
  },
}));

// 09:42:10 UTC = 10:42 à Zurich (heure du site), quelle que soit l'horloge du poste.
const SERVER_TIME = "2026-11-28T09:42:10.000Z";
const site = { public_id: "s1", name: "Siège", time_zone: "Europe/Zurich" };
const presence = {
  sites: [{ public_id: "s1", name: "Siège" }],
  site,
  total: 1,
  generated_at: SERVER_TIME,
  rows: [
    {
      check_in_id: "c1",
      visitor: "Marie Curie",
      company: "Radium SA",
      host: "David Favre",
      arrived_at: "2026-11-28T08:00:00Z",
      visitor_type: "Visiteur",
      badge: null,
    },
  ],
};
const emergency = {
  sites: [{ public_id: "s1", name: "Siège" }],
  site: { ...site, assembly_points: [] },
  evacuation: null,
  counts: { total: 1, safe: 0, missing: 0, left: 0 },
  server_time: SERVER_TIME,
  rows: [
    {
      tenant: "Acme SA",
      check_in_id: "c1",
      visitor: "Marie Curie",
      company: "Radium SA",
      host: "David Favre",
      participants: 1,
      people: 1,
      arrived_at: "2026-11-28T08:00:00Z",
      left_at: null,
      mark: null,
    },
  ],
};
const kiosks = {
  kiosks: [
    {
      public_id: "k1",
      name: "Tablette du hall",
      site: "Siège",
      site_id: "s1",
      time_zone: "Europe/Zurich",
      printer_name: null,
      active: true,
      online: true,
      last_seen_at: SERVER_TIME,
      offline_since: null,
      revoked_at: null,
    },
  ],
  sites: [{ public_id: "s1", name: "Siège" }],
  server_time: SERVER_TIME,
};

let lost = false;
async function mountServed(component: Component, served: unknown): Promise<VueWrapper<unknown>> {
  vi.mocked(api).mockImplementation(async () => {
    if (lost) throw new NetworkError("Failed to fetch");
    return structuredClone(served) as never;
  });
  const pinia = createPinia();
  setActivePinia(pinia);
  const session = useSessionStore();
  session.boot({
    user: { name: "Hugo Perrin" },
    tenant: { public_id: "t1", name: "Acme SA" },
    permissions: [],
    time_zone: "Europe/Zurich",
  } as unknown as AppContext);
  session.can = () => true;
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/:pathMatch(.*)*", component: { template: "<div />" } }],
  });
  await router.push("/");
  await router.isReady();
  const wrapper = mount(component, {
    attachTo: document.body,
    global: { plugins: [pinia, router, createAppI18n("fr")], stubs: { InvitationsPanel: true } },
  });
  await flushPromises();
  return wrapper;
}

function expectStale(wrapper: VueWrapper<unknown>, rowsSelector: string) {
  expect(wrapper.find('[data-testid="load-failed"]').exists()).toBe(true);
  const notice = wrapper.get('[data-testid="stale-notice"]');
  expect(notice.text()).toContain("Liste de 10:42, pas à jour");
  expect(notice.text()).toContain("il y a 3 minutes");
  const region = wrapper.get(rowsSelector).element.closest("[data-scroll-region]")!;
  expect(region.classList.contains("live-stale")).toBe(true);
  expect(region.getAttribute("aria-describedby")).toBe(notice.attributes("id"));
  expect(wrapper.get(rowsSelector).text()).not.toBe(""); // la dernière liste reste lisible
}
function expectFresh(wrapper: VueWrapper<unknown>, rowsSelector: string) {
  expect(wrapper.find('[data-testid="load-failed"]').exists()).toBe(false);
  expect(wrapper.find('[data-testid="stale-notice"]').exists()).toBe(false);
  const region = wrapper.get(rowsSelector).element.closest("[data-scroll-region]")!;
  expect(region.classList.contains("live-stale")).toBe(false);
  expect(region.hasAttribute("aria-describedby")).toBe(false);
}

describe("listes en direct : liste gardée marquée périmée après un échec (DISP-02)", () => {
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ["setInterval", "clearInterval", "setTimeout", "clearTimeout", "Date"] });
    vi.setSystemTime(new Date("2026-11-28T09:42:10.000Z"));
    lost = false;
    liveRefresh = null;
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.mocked(api).mockReset();
    document.body.innerHTML = "";
  });

  it("Sur site : « Liste de 10:42, pas à jour » et l'âge qui court, puis liste normale à la relecture", async () => {
    const wrapper = await mountServed(Presence, presence);
    expectFresh(wrapper, '[data-testid="presence-rows"]');
    lost = true;
    vi.setSystemTime(new Date("2026-11-28T09:45:20.000Z"));
    liveRefresh!();
    await flushPromises();
    expectStale(wrapper, '[data-testid="presence-rows"]');
    expect(wrapper.text()).toContain("Marie Curie");
    lost = false;
    liveRefresh!();
    await flushPromises();
    expectFresh(wrapper, '[data-testid="presence-rows"]');
  });

  it("Urgence : liste gardée (sécurité) mais marquée, avec le renvoi à la copie hors ligne", async () => {
    const wrapper = await mountServed(Emergency, emergency);
    expectFresh(wrapper, '[data-testid="emergency-rows"]');
    lost = true;
    vi.setSystemTime(new Date("2026-11-28T09:45:20.000Z"));
    await vi.advanceTimersByTimeAsync(5000);
    await flushPromises();
    expectStale(wrapper, '[data-testid="emergency-rows"]');
    expect(wrapper.get('[data-testid="stale-notice"] a').attributes("href")).toBe(
      "/app-emergency-offline.html",
    );
    expect(wrapper.get('[data-testid="counters"]').classes()).toContain("live-stale");
    lost = false;
    await vi.advanceTimersByTimeAsync(5000);
    await flushPromises();
    expectFresh(wrapper, '[data-testid="emergency-rows"]');
  });

  it("Bornes : liste gardée marquée à la relecture des 30 s qui échoue", async () => {
    const wrapper = await mountServed(Kiosks, kiosks);
    expectFresh(wrapper, '[data-testid="kiosks"]');
    lost = true;
    vi.setSystemTime(new Date("2026-11-28T09:45:20.000Z"));
    await vi.advanceTimersByTimeAsync(30_000);
    await flushPromises();
    expectStale(wrapper, '[data-testid="kiosks"]');
  });
});
