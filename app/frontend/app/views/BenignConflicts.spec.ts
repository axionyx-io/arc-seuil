// Exigences couvertes : INT-01 (synchronisation de l'annuaire), VIS-16 (approbations), §7.5.
// (ordre d'Axionyx du 28/11, lot C) : un message bénin s'affichait en bandeau ROUGE d'erreur (« ! Une synchronisation a
// déjà été demandée il y a moins de 5 minutes. », annuaire à jour). Une demande déjà faite ou une décision déjà prise
// ailleurs est une INFORMATION : pas de role="alert", pas de flash--alert, et la phrase dit l'état (heure de la demande,
// heure à partir de laquelle une nouvelle demande est possible).
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import Directory from "./admin/Directory.vue";
import Approvals from "./Approvals.vue";
import WatchlistAlerts from "@/app/components/WatchlistAlerts.vue";
import { useSessionStore } from "@/app/stores/session";
import type { AppContext } from "@/app/types";
import { createAppI18n } from "@/lib/i18n";
import { api, ApiError } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));
vi.mock("@/lib/cable", () => ({ live: () => ({ stop: () => undefined }) }));

function mountView(component: Parameters<typeof mount>[0]) {
  setActivePinia(createPinia());
  return mount(component, { attachTo: document.body, global: { plugins: [createAppI18n("fr")] } });
}

describe("messages bénins en information, jamais en alerte", () => {
  afterEach(() => {
    vi.mocked(api).mockReset();
    document.body.innerHTML = "";
  });

  it("Annuaire : une deuxième demande en moins de 5 min dit l'heure de la demande et quand redemander, sans alerte", async () => {
    vi.mocked(api).mockImplementation(async (_path: string, init?: RequestInit) => {
      if (init?.method === "POST") throw new ApiError(429, { error: "throttled" });
      return {
        last_run: { action: "directory.synced", occurred_at: "2026-11-28T09:40:00Z", data: { seen: 3 } },
        throttle_seconds: 300,
        can_force: false,
        requested_at: "2026-11-28T09:39:30Z",
        pending: false,
        stalled: false,
      } as never;
    });
    const wrapper = mountView(Directory);
    await flushPromises();
    await wrapper.get("button.button").trigger("click");
    await flushPromises();
    expect(wrapper.find('[role="alert"]').exists()).toBe(false);
    expect(wrapper.find(".flash--alert").exists()).toBe(false);
    const info = wrapper.get('[data-testid="directory-throttled"]');
    expect(info.attributes("role")).toBe("status");
    expect(info.classes()).toContain("flash--notice");
    // 09:39:30 UTC = 10:39 à Zurich ; nouvelle demande possible 5 min plus tard (10:44).
    expect(info.text()).toContain("10:39");
    expect(info.text()).toContain("10:44");
  });

  it("Approbations : une visite déjà décidée par un autre approbateur est une information", async () => {
    vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
      if (init?.method === "POST") throw new ApiError(409, { error: "already_decided" });
      expect(path).toBe("/app/approvals");
      return {
        approvals: [
          {
            public_id: "a1",
            status: "pending",
            scheduled_at: "2026-11-30T09:00:00Z",
            duration_min: 60,
            site: "Siège",
            time_zone: "Europe/Zurich",
            host: "David Favre",
            visitor_type: "Visiteur",
            visitors: 1,
            purpose: null,
            series: false,
          },
        ],
      } as never;
    });
    const wrapper = mountView(Approvals);
    await flushPromises();
    await wrapper.get('[data-action="approve"]').trigger("click");
    await flushPromises();
    expect(wrapper.find('[role="alert"]').exists()).toBe(false);
    const info = wrapper.get('[role="status"]');
    expect(info.text()).toContain("vient d'être décidée par un autre approbateur");
  });

  it("Alertes de surveillance : une alerte déjà traitée ailleurs est une information, la liste est relue", async () => {
    const paths: string[] = [];
    vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
      paths.push(path);
      if (init?.method === "POST") throw new ApiError(409, { error: "already_handled" });
      if (path.includes("summary")) return { open: 1, latest: `${paths.length}` } as never;
      return {
        alerts: [
          {
            public_id: "w1",
            state: "open",
            trigger: "arrival",
            match: "strict",
            score: 100,
            kind: "banned",
            created_at: "2026-11-28T09:00:00Z",
            entry: { public_id: "e1", name: "Ivan Interdit", company: null, reason: null },
            visitor: { name: "Ivan Interdit", company: null },
            visit: null,
            arrived_at: null,
            left_at: null,
            handled_by: null,
            handled_at: null,
          },
        ],
      } as never;
    });
    setActivePinia(createPinia());
    useSessionStore().boot({
      tenant: { public_id: "t1", name: "Acme SA" },
      permissions: [],
    } as unknown as AppContext);
    const wrapper = mount(WatchlistAlerts, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    const button = wrapper.findAll("button").find((b) => b.text().startsWith("Lever"));
    await button!.trigger("click");
    await flushPromises();
    expect(wrapper.find('[role="alert"]').exists()).toBe(false);
    expect(wrapper.get('[role="status"]').text()).toContain("vient d'être traitée par une autre personne");
    expect(paths.filter((p) => p === "/app/watchlist_alerts").length).toBe(2);
  });
});
