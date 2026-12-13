// Exigences couvertes : URG-03 (refonte visuelle 27/11, point 21 « zéro manque », constat du robot
// de parcours) : un appel sans personne sur site, ou une recherche sans résultat, laissait la
// liste vide sans un mot. L'écran dit qu'il n'y a personne à appeler, ou qu'aucun nom ne correspond.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import RollCall from "./RollCall.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));
vi.mock("vue-router", () => ({ useRoute: () => ({ query: {} }), useRouter: () => ({ replace: vi.fn() }) }));

const base = {
  evacuation: { public_id: "e1", drill: true, started_at: "2026-11-27T21:00:00Z", ended_at: null },
  site: {
    name: "Siège",
    time_zone: "Europe/Zurich",
    assembly_points: [{ key: "nord", name: "Parking nord" }],
  },
};
const row = {
  check_in_id: "c1",
  visitor: "Claire Exemple",
  company: "Exemple SA",
  people: 1,
  mark: null,
  left_at: null,
};

function mountWith(rows: unknown[]) {
  vi.mocked(api).mockResolvedValue({
    ...base,
    counts: { total: rows.length, safe: 0, missing: rows.length },
    rows,
  } as never);
  return mount(RollCall, { props: { id: "e1" }, global: { plugins: [createAppI18n("fr")] } });
}

describe("Appel d'évacuation : listes vides expliquées (URG-03)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("dit qu'il n'y a personne à appeler quand personne n'est sur site", async () => {
    const wrapper = mountWith([]);
    await flushPromises();
    expect(wrapper.get("[data-testid=roll-call-empty]").text()).toBe(
      "Personne n'était sur site au lancement : il n'y a personne à appeler.",
    );
  });

  it("dit qu'aucun nom ne correspond à la recherche", async () => {
    const wrapper = mountWith([row]);
    await flushPromises();
    await wrapper.get("input[type=search]").setValue("zzqxw");
    expect(wrapper.findAll("[data-testid=roll-call-rows] li")).toHaveLength(0);
    expect(wrapper.get("[data-testid=roll-call-empty]").text()).toBe("Aucun nom ne correspond à « zzqxw ».");
  });
});
