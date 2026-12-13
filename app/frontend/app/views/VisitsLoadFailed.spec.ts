// Exigences couvertes : DISP-02, §7.5, VIS-09 (décision d'Axionyx du 28/11, lot C) : « Mes visites » dont la lecture
// est perdue ne dit pas « Aucune visite » ; « Réponse non reçue » et « Réessayer », qui relit la liste.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises } from "@vue/test-utils";
import Visits from "./Visits.vue";
import { api } from "@/lib/api";
import { expectLoadFailed, mountLostThenServed } from "@/lib/load_failed_testing";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Mes visites : réponse perdue (DISP-02)", () => {
  afterEach(() => {
    vi.mocked(api).mockReset();
    document.body.innerHTML = "";
  });

  it("dit « Réponse non reçue » au lieu d'« Aucune visite », puis « Réessayer » affiche la liste", async () => {
    const { wrapper, serve } = await mountLostThenServed(Visits, () => ({
      visits: [
        {
          public_id: "v1",
          scheduled_at: "2026-11-30T09:00:00Z",
          time_zone: "Europe/Zurich",
          visitors: [{ name: "Marie Curie", company: null }],
          participants_count: 1,
          host: "David Favre",
          site: "Siège",
          status: "expected",
        },
      ],
      more: false,
      per_page: 20,
    }));
    const retry = expectLoadFailed(wrapper, "Aucune visite.");
    serve();
    await retry.trigger("click");
    await flushPromises();
    expect(wrapper.find('[data-testid="load-failed"]').exists()).toBe(false);
    expect(wrapper.find('[data-testid="visits"]').text()).toContain("Marie Curie");
    expect(vi.mocked(api).mock.calls.at(-1)![0]).toBe("/app/visits?tab=upcoming&page=1");
  });
});
