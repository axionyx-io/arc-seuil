// Exigences couvertes : ADM-16, REC-01, §7.5 (tour du CDC du 28/11, lot B) : au registre, le filtre « Entrée » proposait
// « Tous » (accord faux) ; il propose « Toutes les entrées » (DE « Alle Eingänge », EN « All entrances »).
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import Registry from "./Registry.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { testRouter } from "@/test/router";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Registre : filtre « Entrée »", () => {
  it.each([
    ["fr", "Toutes les entrées"],
    ["de", "Alle Eingänge"],
    ["en", "All entrances"],
  ])("en %s, la première option est « %s »", async (locale, all) => {
    setActivePinia(createPinia());
    vi.mocked(api).mockResolvedValue({
      sites: [{ public_id: "s1", name: "Hall" }],
      site: {
        public_id: "s1",
        name: "Hall",
        time_zone: "Europe/Zurich",
        shared: false,
        entrances: [
          { key: "principale", name: "Entrée principale" },
          { key: "quai", name: "Quai" },
        ],
      },
      date: "2026-11-16",
      today: true,
      tenants: [],
      hosts: [],
      rows: [],
    } as never);
    const wrapper = mount(Registry, {
      attachTo: document.body,
      global: { plugins: [testRouter(), createAppI18n(locale)] },
    });
    await flushPromises();
    expect(wrapper.get("select[name='entrance'] option").text()).toBe(all);
    wrapper.unmount();
  });
});
