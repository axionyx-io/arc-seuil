// Exigences couvertes : NOT-05 (refonte visuelle 27/11, point 21 « zéro plantage », constats du robot
// de parcours) : une case refusée par le serveur restait affichée dans l'état refusé (l'écran
// mentait sur le canal réel), et une recherche de collègue sans résultat n'affichait rien.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Preferences from "./Preferences.vue";
import { createAppI18n } from "@/lib/i18n";
import { api, ApiError } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const prefs = {
  email: true,
  teams: false,
  teams_available: true,
  teams_mode: "simulated",
  delegate: null,
  delegators: [],
};

function mountView(patch: () => Promise<unknown>, colleagues: unknown[] = []) {
  vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
    if (path.startsWith("/app/preferences/colleagues")) return { colleagues } as never;
    if (init?.method === "PATCH") return patch() as never;
    if (path === "/app/preferences") return { preferences: { ...prefs } } as never;
    return {} as never; // présence du collaborateur : hors sujet ici
  });
  return mount(Preferences, {
    attachTo: document.body,
    global: { plugins: [createAppI18n("fr")], stubs: { EmployeePresencePanel: true } },
  });
}

describe("Mes notifications : refus et recherche vide (NOT-05)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("recoche « Par e-mail » quand le serveur refuse de retirer le dernier canal, et dit pourquoi", async () => {
    const wrapper = mountView(async () => {
      throw new ApiError(422, { details: ["Gardez au moins un canal pour vos avis : e-mail ou Teams."] });
    });
    await flushPromises();
    const email = wrapper.get<HTMLInputElement>("input[type=checkbox]:not([name=teams])");
    await email.setValue(false);
    await flushPromises();
    expect(wrapper.get("[role=alert]").text()).toContain("Gardez au moins un canal");
    expect(email.element.checked).toBe(true);
  });

  it("dit qu'aucun collègue ne correspond à la recherche", async () => {
    const wrapper = mountView(async () => ({ preferences: prefs }), []);
    await flushPromises();
    await wrapper.get("#delegate-query").setValue("zzqxw");
    await flushPromises();
    expect(wrapper.get("[data-testid=delegate-none]").text()).toBe(
      "Aucun collègue ne correspond à « zzqxw ».",
    );
  });
});

// Relecture du PDF du 28/11 (lot C, mineur a) : « Teams (Simulation (aucun système réel relié)) », double parenthèse.
describe("Mes notifications : mode simulé de Teams (NOT-05)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("écrit le mode simulé sans double parenthèse", async () => {
    const wrapper = mountView(async () => ({ preferences: prefs }));
    await flushPromises();
    const label = wrapper
      .get("input[name=teams]")
      .element.closest("label")!
      .textContent!.replace(/\s+/g, " ");
    expect(label).toContain("Simulation (aucun système réel relié)");
    expect(label).not.toMatch(/\(\s*Simulation|\)\s*\)/);
  });
});
