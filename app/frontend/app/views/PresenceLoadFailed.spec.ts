// Exigences couvertes : DISP-02, §7.5, REC-02 (décision d'Axionyx du 28/11, lot C) : « Sur site » dont la lecture est
// perdue ne dit pas « Personne sur site » ; « Réponse non reçue » et « Réessayer », qui relit la liste.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises } from "@vue/test-utils";
import Presence from "./Presence.vue";
import { api } from "@/lib/api";
import { expectLoadFailed, mountLostThenServed } from "@/lib/load_failed_testing";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));
vi.mock("@/lib/cable", () => ({ live: () => ({ stop: () => undefined }) }));

describe("Sur site : réponse perdue (DISP-02)", () => {
  afterEach(() => {
    vi.mocked(api).mockReset();
    document.body.innerHTML = "";
  });

  it("dit « Réponse non reçue » au lieu de « Personne sur site », puis « Réessayer » affiche les présents", async () => {
    const { wrapper, serve } = await mountLostThenServed(Presence, () => ({
      sites: [{ public_id: "s1", name: "Siège" }],
      site: { public_id: "s1", name: "Siège", time_zone: "Europe/Zurich" },
      total: 1,
      rows: [
        {
          check_in_id: "c1",
          visitor: "Marie Curie",
          company: "Radium SA",
          host: "David Favre",
          arrived_at: "2026-11-28T08:00:00Z",
          visitor_type: "Visiteur",
          badge: null,
        },
      ],
    }));
    const retry = expectLoadFailed(wrapper, "Personne sur site pour l'instant.");
    serve();
    await retry.trigger("click");
    await flushPromises();
    expect(wrapper.find('[data-testid="load-failed"]').exists()).toBe(false);
    expect(wrapper.text()).toContain("Marie Curie");
  });
});
