// Exigences couvertes : URG-01, §7.5 (tour du CDC du 28/11, lot B) : hors évacuation, la liste d'urgence affichait une
// colonne « État » vide sur toutes les lignes ; elle n'apparaît que pendant une évacuation (ou si une ligne a un état).
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import Emergency from "./Emergency.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const row = {
  check_in_id: "c1",
  visitor: "Marie Curie",
  company: null,
  people: 1,
  host: "David Favre",
  employee: false,
  tenant: "Acme SA",
  arrived_at: "2026-11-16T07:00:00Z",
  left_at: null,
  mark: null,
};
const base = {
  sites: [{ public_id: "s1", name: "Hall" }],
  site: { public_id: "s1", name: "Hall", time_zone: "Europe/Zurich", assembly_points: [] },
  sms_available: true,
  last_ended: null,
  counts: { total: 1, safe: 0, missing: 1, left: 0 },
  server_time: "2026-11-16T07:01:00Z",
  rows: [row],
};
const evacuation = {
  public_id: "e1",
  drill: true,
  started_at: "2026-11-16T07:00:30Z",
  ended_at: null,
  triggered_by: "Chantal Rossi",
  tenant_name: "Acme SA",
  sms: {},
};

async function headers(data: object) {
  setActivePinia(createPinia());
  vi.mocked(api).mockImplementation(async () => structuredClone(data) as never);
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/:p(.*)*", component: { template: "<div/>" } }],
  });
  const wrapper = mount(Emergency, {
    attachTo: document.body,
    global: { plugins: [createAppI18n("fr"), router] },
  });
  await flushPromises();
  const result = {
    headers: wrapper.findAll("[data-testid='emergency-rows'] th").map((th) => th.text()),
    cells: wrapper.findAll("[data-testid='emergency-rows'] tbody tr:first-child td").length,
  };
  wrapper.unmount();
  return result;
}

describe("Urgence : colonne « État » (URG-01)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("hors évacuation, pas de colonne « État » (ni de cellule vide)", async () => {
    const { headers: th, cells } = await headers({ ...base, evacuation: null });
    expect(th).not.toContain("État");
    expect(cells).toBe(th.length);
  });

  it("pendant une évacuation, la colonne « État » est là", async () => {
    const { headers: th, cells } = await headers({ ...base, evacuation });
    expect(th).toContain("État");
    expect(cells).toBe(th.length);
  });
});
