// Exigences couvertes : STA-01 (tableau de bord : visites et arrivées), STA-04. (ordre d'Axionyx du
// 28/11, lot C ; relecture du PDF 3.16) : « 262 arrivées » pour « 212 visites », sans explication à l'écran. Une visite
// de groupe compte une arrivée par personne : l'écran le dit dès que les arrivées dépassent les visites.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Statistics from "./Statistics.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

function served(visits: number, arrivals: number) {
  return (path: string) =>
    path.startsWith("/app/statistics/contractors")
      ? { from: "2026-10-30", to: "2026-11-28", companies: [], total_hours: 0, intact_from: null }
      : {
          from: "2026-10-30",
          to: "2026-11-28",
          totals: { visits, arrivals, no_shows: 0 },
          rates: { preannounce: null, signature: null },
          by_hour: Array(24).fill(0),
          peak_hour: null,
          hours_coverage: null,
          average_stay_min: null,
          by_day: [],
          by_type: [],
          by_site: [],
          by_host: [],
          by_tenant: [],
          sites: [],
        };
}
async function mountWith(locale: string, visits: number, arrivals: number) {
  const answer = served(visits, arrivals);
  vi.mocked(api).mockImplementation(async (path: string) => answer(path) as never);
  const wrapper = mount(Statistics, {
    attachTo: document.body,
    global: { plugins: [createAppI18n(locale)], stubs: { ScheduledExports: true } },
  });
  await flushPromises();
  return wrapper;
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Statistiques : arrivées plus nombreuses que les visites", () => {
  it.each([
    ["fr", /une visite de groupe compte une arrivée par personne/i],
    ["de", /Gruppenbesuch zählt eine Ankunft pro Person/i],
    ["en", /group visit counts one arrival per person/i],
  ])("%s : la légende explique l'écart, reliée aux deux tuiles", async (locale, text) => {
    const wrapper = await mountWith(locale, 212, 262);
    const legend = wrapper.find('[data-testid="stat-arrivals-legend"]');
    expect(legend.exists()).toBe(true);
    expect(legend.text()).toMatch(text);
    const id = legend.attributes("id");
    expect(id).toBeTruthy();
    const tiles = wrapper.findAll('[data-testid="stat-tiles"] .tile');
    expect(tiles[0].attributes("aria-describedby")).toBe(id);
    expect(tiles[1].attributes("aria-describedby")).toBe(id);
  });

  it("pas de légende quand les arrivées ne dépassent pas les visites", async () => {
    const wrapper = await mountWith("fr", 212, 180);
    expect(wrapper.find('[data-testid="stat-arrivals-legend"]').exists()).toBe(false);
    expect(
      wrapper.findAll('[data-testid="stat-tiles"] .tile')[1].attributes("aria-describedby"),
    ).toBeUndefined();
  });

  it("les tableaux des statistiques ont des en-têtes collants", async () => {
    const answer = served(10, 12);
    vi.mocked(api).mockImplementation(async (path: string) => {
      const body = answer(path) as Record<string, unknown>;
      if (!path.startsWith("/app/statistics/contractors"))
        body.by_hour = Array.from({ length: 24 }, (_, h) => h + 1);
      return body as never;
    });
    const wrapper = mount(Statistics, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")], stubs: { ScheduledExports: true } },
    });
    await flushPromises();
    expect(wrapper.get('[data-testid="stats-by-hour"]').classes()).toContain("table--sticky");
  });
});
