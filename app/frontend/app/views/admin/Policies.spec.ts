// Exigences couvertes : ADM-07 (règlements : version, langue, durée de validité). (ordre d'Axionyx
// du 28/11, lot C ; relecture du PDF) : deux lignes au même titre « Consignes de sécurité » (v1 avec 306 signatures,
// v2 active avec 0), sans autre distinction que le numéro de version, ni date. Un type = un groupe : la version en
// vigueur en tête, marquée et datée ; les versions précédentes repliées, avec leurs signatures.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import Policies from "./Policies.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
import type { AppContext } from "@/app/types";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const row = (over: Record<string, unknown>) => ({
  kind: "safety",
  title: "Consignes de sécurité",
  validity_days: 365,
  document: null,
  ...over,
});
const policies = [
  row({ public_id: "s2", version: 2, active: true, signatures_count: 0, created_at: "2026-11-27T08:15:00Z" }),
  row({
    public_id: "s1",
    version: 1,
    active: false,
    signatures_count: 306,
    created_at: "2026-03-02T09:00:00Z",
  }),
  row({
    public_id: "i1",
    kind: "internal",
    title: "Règlement intérieur",
    version: 1,
    active: true,
    signatures_count: 12,
    created_at: "2026-01-05T09:00:00Z",
  }),
];

async function mountView(locale = "fr") {
  vi.mocked(api).mockResolvedValue({ policies: structuredClone(policies) } as never);
  const pinia = createPinia();
  setActivePinia(pinia);
  useSessionStore().boot({ time_zone: "Europe/Zurich", permissions: [] } as unknown as AppContext);
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/:pathMatch(.*)*", component: { template: "<div />" } }],
  });
  await router.push("/admin/policies");
  const wrapper = mount(Policies, {
    attachTo: document.body,
    global: { plugins: [pinia, router, createAppI18n(locale)] },
  });
  await flushPromises();
  return wrapper;
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Règlements : un groupe par type, version en vigueur en tête", () => {
  it("le titre n'apparaît qu'une fois au premier plan, la version en vigueur est marquée et datée", async () => {
    const wrapper = await mountView();
    const groups = wrapper.findAll('[data-testid="policy-group"]');
    expect(groups.map((g) => g.attributes("data-kind"))).toEqual(["internal", "safety"]);
    const safety = groups[1];
    const current = safety.get('[data-testid="policy-current"]');
    expect(current.text()).toContain("Consignes de sécurité");
    expect(current.text()).toMatch(/v2/);
    expect(current.text()).toContain("En vigueur");
    expect(current.text()).toContain("27 nov. 2026");
    expect(current.find("a").attributes("href")).toContain("/admin/policies/s2");
    // Hors du repli, le titre n'est écrit qu'une fois.
    const visible = safety.findAll("a").filter((a) => !a.element.closest("details"));
    expect(visible.filter((a) => a.text().includes("Consignes de sécurité"))).toHaveLength(1);
  });

  it("les versions précédentes sont repliées, avec leur nombre de signatures et leur date", async () => {
    const wrapper = await mountView();
    const older = wrapper.findAll('[data-testid="policy-group"]')[1].get('[data-testid="policy-older"]');
    expect(older.element.tagName).toBe("DETAILS");
    expect((older.element as HTMLDetailsElement).open).toBe(false);
    expect(older.get("summary").text()).toBe("Versions précédentes (1) · 306 signatures");
    expect(older.text()).toMatch(/v1/);
    expect(older.text()).toContain("2 mars 2026");
    expect(older.text()).toContain("Remplacée");
  });

  it("un type sans version précédente n'a pas de repli ; textes en allemand et en anglais", async () => {
    const fr = await mountView();
    expect(fr.findAll('[data-testid="policy-group"]')[0].find('[data-testid="policy-older"]').exists()).toBe(
      false,
    );
    fr.unmount();
    const de = await mountView("de");
    expect(de.get('[data-testid="policy-older"] summary').text()).toBe(
      "Frühere Versionen (1) · 306 Unterschriften",
    );
    de.unmount();
    const en = await mountView("en");
    expect(en.get('[data-testid="policy-older"] summary').text()).toBe(
      "Previous versions (1) · 306 signatures",
    );
    expect(en.get('[data-kind="safety"] [data-testid="policy-current"]').text()).toContain("27 Nov 2026");
  });
});
