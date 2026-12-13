// Exigences couvertes : STA-05, §7.5 (tour du CDC du 28/11, lot B) : le texte d'introduction des heures des
// intervenants affichait la valeur technique « contractor » ; il nomme le type « Intervenant », en FR, DE et EN.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Statistics from "./Statistics.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const stats = {
  from: "2026-05-01",
  to: "2026-11-14",
  totals: { visits: 0, arrivals: 0, no_shows: 0 },
  rates: { preannounce: null, signature: null },
  by_hour: Array(24).fill(0),
  peak_hour: null,
  hours_coverage: null,
  average_stay_min: null,
  by_day: [],
  by_type: [],
  by_site: [],
  by_host: [],
  sites: [],
};
const hours = { from: "2026-05-01", to: "2026-11-14", companies: [], total_hours: 0, intact_from: null };

describe("Statistiques : introduction des heures des intervenants (STA-05)", () => {
  it.each([
    ["fr", "Intervenant"],
    ["de", "Handwerker"],
    ["en", "Contractor"],
  ])("en %s, nomme le type « %s » sans la valeur technique « contractor »", async (locale, name) => {
    vi.mocked(api).mockImplementation(async (path: string) => {
      if (path.startsWith("/app/statistics/contractors")) return structuredClone(hours) as never;
      if (path.startsWith("/app/statistics")) return structuredClone(stats) as never;
      return { scheduled_exports: [] } as never;
    });
    const wrapper = mount(Statistics, { global: { plugins: [createAppI18n(locale)] } });
    await flushPromises();
    const intro = wrapper.get("[data-testid='stats-contractors'] p.muted").text();
    expect(intro).not.toMatch(/contractor\b/);
    expect(intro).toContain(name);
    wrapper.unmount();
  });
});
