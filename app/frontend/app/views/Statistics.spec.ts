// Exigences couvertes : STA-03 (filtres de période, même période à l'écran et dans le CSV), STA-04, STA-05 (les deux
// requêtes du chargement) : quand la période change pendant qu'une demande court encore, seule la DERNIÈRE demande
// écrit à l'écran, la précédente est annulée, et une réponse ou une erreur périmée arrivée après est ignorée (cause du
// rouge de statistics_periods_spec:43 sur lot4/integration 1533855).
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Statistics from "./Statistics.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

type Pending = {
  path: string;
  signal?: AbortSignal | null;
  resolve: (value: unknown) => void;
  reject: (error: unknown) => void;
};
const pending: Pending[] = [];

function stats(visits: number) {
  return {
    from: "2026-05-01",
    to: "2026-11-14",
    totals: { visits, arrivals: 0, no_shows: 0 },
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
const hours = { from: "2026-05-01", to: "2026-11-14", companies: [], total_hours: 0, intact_from: null };

// Répond à toutes les demandes en cours pour une période (statistiques et heures des intervenants).
function answer(range: string, visits: number) {
  for (const p of pending.filter((p) => p.path.includes(`range=${range}`))) {
    p.resolve(p.path.startsWith("/app/statistics/contractors") ? hours : stats(visits));
  }
}

function tile() {
  return document.querySelector("[data-testid='stat-tiles'] .tile strong")?.textContent;
}

describe("Statistics : réponses périmées (STA-03)", () => {
  afterEach(() => {
    pending.length = 0;
    document.body.innerHTML = "";
  });

  it("garde la période choisie quand la réponse de la période précédente arrive APRÈS la sienne", async () => {
    vi.mocked(api).mockImplementation(
      (path: string, init?: RequestInit) =>
        new Promise((resolve, reject) => pending.push({ path, signal: init?.signal, resolve, reject })),
    );
    const wrapper = mount(Statistics, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises(); // chargement initial : 30 jours, en cours
    const sixMonths = wrapper.findAll("button").find((b) => b.text() === "6 mois")!;
    await sixMonths.trigger("click"); // 6 mois, en cours
    answer("6m", 3); // la réponse de 6 mois arrive d'abord…
    await flushPromises();
    expect(tile()).toBe("3");
    answer("30d", 2); // … celle de 30 jours ensuite : ignorée
    await flushPromises();
    expect(tile()).toBe("3");
    expect(sixMonths.attributes("aria-pressed")).toBe("true");
  });

  it("7 jours puis 30 jours, première réponse retardée : l'écran ET les deux liens CSV disent 30 jours ; la demande de 7 jours est annulée", async () => {
    vi.mocked(api).mockImplementation(
      (path: string, init?: RequestInit) =>
        new Promise((resolve, reject) => pending.push({ path, signal: init?.signal, resolve, reject })),
    );
    const wrapper = mount(Statistics, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    answer("30d", 9); // chargement initial servi
    await flushPromises();
    const button = (label: string) => wrapper.findAll("button").find((b) => b.text() === label)!;
    await button("7 jours").trigger("click"); // 7 jours : réponse RETARDÉE
    await button("30 jours").trigger("click"); // 30 jours
    const late = pending.filter((p) => p.path.includes("range=7d"));
    expect(late).toHaveLength(2); // statistiques + heures des intervenants
    expect(late.every((p) => p.signal?.aborted)).toBe(true);
    answer("30d", 4);
    await flushPromises();
    answer("7d", 1); // arrive malgré l'annulation : ignorée
    await flushPromises();
    expect(tile()).toBe("4");
    const links = wrapper.findAll("a[download]").map((a) => a.attributes("href"));
    expect(links).toHaveLength(2); // agrégats et heures des intervenants
    expect(links.every((href) => href?.includes("range=30d"))).toBe(true);
  });

  it("n'affiche pas l'erreur d'une demande périmée", async () => {
    vi.mocked(api).mockImplementation(
      (path: string, init?: RequestInit) =>
        new Promise((resolve, reject) => pending.push({ path, signal: init?.signal, resolve, reject })),
    );
    const wrapper = mount(Statistics, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    await wrapper
      .findAll("button")
      .find((b) => b.text() === "6 mois")!
      .trigger("click");
    answer("6m", 3);
    await flushPromises();
    for (const p of pending.filter((p) => p.path.includes("range=30d"))) p.reject(new Error("réseau"));
    await flushPromises();
    expect(wrapper.find("[role='alert']").exists()).toBe(false);
    expect(tile()).toBe("3");
  });
});
