// Exigences couvertes : DISP-02, §7.5, REC-01 (décision d'Axionyx du 28/11, lot C) : le registre dont la lecture est
// perdue ne dit pas « Aucune visite ce jour-là » ; « Réponse non reçue » et « Réessayer », qui relit le registre.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises } from "@vue/test-utils";
import Registry from "./Registry.vue";
import { api } from "@/lib/api";
import { expectLoadFailed, mountLostThenServed } from "@/lib/load_failed_testing";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Registre : réponse perdue (DISP-02)", () => {
  afterEach(() => {
    vi.mocked(api).mockReset();
    document.body.innerHTML = "";
  });

  it("dit « Réponse non reçue » au lieu d'un registre vide, puis « Réessayer » affiche les visites", async () => {
    const { wrapper, serve } = await mountLostThenServed(Registry, () => ({
      sites: [{ public_id: "s1", name: "Siège" }],
      site: { public_id: "s1", name: "Siège", time_zone: "Europe/Zurich", shared: false },
      date: "2026-11-28",
      today: true,
      total: 1,
      rows: [
        {
          visit_id: "v1",
          check_in_id: null,
          visitor: "Marie Curie",
          company: "Radium SA",
          host: "David Favre",
          scheduled_at: "2026-11-28T09:00:00Z",
          arrived_at: null,
          left_at: null,
          status: "expected",
        },
      ],
    }));
    const retry = expectLoadFailed(wrapper, "Aucune visite ce jour-là.");
    serve();
    await retry.trigger("click");
    await flushPromises();
    expect(wrapper.find('[data-testid="load-failed"]').exists()).toBe(false);
    expect(wrapper.text()).toContain("Marie Curie");
  });
});
