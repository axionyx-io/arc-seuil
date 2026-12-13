// Exigences couvertes : REC-01, REC-03 (refonte visuelle 27/11, point 21 « zéro manque », constat de la passe visuelle
// sur la démo à 21h) : l'accueil affichait « Attendus 6 » et, juste dessous, « Aucune arrivée attendue aujourd'hui »,
// les six visiteurs ayant dépassé leur heure. L'écran dit maintenant combien d'attendus sont en retard, et ne prétend
// plus qu'aucune arrivée n'est attendue.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import Home from "./Home.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
import type { AppContext } from "@/app/types";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const NOW = "2026-11-27T20:00:00.000Z";
function row(hoursFromNow: number) {
  return {
    scheduled_at: new Date(Date.parse(NOW) + hoursFromNow * 3_600_000).toISOString(),
    duration_min: 60,
    visitor_name: "Claire Exemple",
    company: "Exemple SA",
    host_name: "Marc Roux",
    status: "expected",
  };
}

function mountWith(expectedRows: ReturnType<typeof row>[]) {
  vi.mocked(api).mockImplementation(async (path: string) => {
    const status = new URL(path, "http://x").searchParams.get("status");
    const rows = status === "expected" ? expectedRows : [];
    return {
      site: { name: "Siège", time_zone: "Europe/Zurich" },
      rows,
      total: rows.length,
      more: false,
      server_time: NOW,
    } as never;
  });
  const pinia = createPinia();
  setActivePinia(pinia);
  useSessionStore().boot({
    permissions: ["registry.read_site"],
    user: { name: "Hugo Perrin" },
  } as unknown as AppContext);
  return mount(Home, {
    attachTo: document.body,
    global: {
      plugins: [pinia, createAppI18n("fr")],
      stubs: { RouterLink: { template: "<a><slot /></a>" }, Kiosks: true, FirstSteps: true },
    },
  });
}

describe("Accueil : attendus en retard (REC-01)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("ne dit pas « aucune arrivée attendue » quand six attendus ont dépassé leur heure, et dit qu'ils sont en retard", async () => {
    const wrapper = mountWith([row(-5), row(-4), row(-4), row(-3), row(-3), row(-2)]);
    await flushPromises();
    const text = wrapper.text();
    expect(wrapper.get("[data-kpi='expected']").text()).toBe("6");
    expect(text).not.toContain("Aucune arrivée attendue aujourd'hui");
    expect(wrapper.get("[data-testid='home-late']").text()).toContain(
      "6 visiteurs attendus ne sont pas encore arrivés",
    );
  });

  it("montre les prochaines arrivées et un seul attendu en retard au singulier", async () => {
    const wrapper = mountWith([row(-2), row(1)]);
    await flushPromises();
    expect(wrapper.findAll(".next-row")).toHaveLength(1);
    expect(wrapper.get("[data-testid='home-late']").text()).toContain(
      "1 visiteur attendu n'est pas encore arrivé",
    );
  });

  it("garde « aucune arrivée attendue » quand personne n'est attendu", async () => {
    const wrapper = mountWith([]);
    await flushPromises();
    expect(wrapper.text()).toContain("Aucune arrivée attendue aujourd'hui");
    expect(wrapper.find("[data-testid='home-late']").exists()).toBe(false);
  });
});
