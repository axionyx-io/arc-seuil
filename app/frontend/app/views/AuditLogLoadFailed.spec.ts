// Exigences couvertes : DISP-02, §7.5, ADM-10 (décision d'Axionyx du 28/11, lot C) : le journal dont la lecture est
// perdue montre « Réponse non reçue » et « Réessayer » (avant : un message seul, sans relance ni filtres).
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises } from "@vue/test-utils";
import AuditLog from "./AuditLog.vue";
import { api } from "@/lib/api";
import { expectLoadFailed, mountLostThenServed } from "@/lib/load_failed_testing";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Journal : réponse perdue (DISP-02)", () => {
  afterEach(() => {
    vi.mocked(api).mockReset();
    document.body.innerHTML = "";
  });

  it("dit « Réponse non reçue », puis « Réessayer » affiche les événements", async () => {
    const { wrapper, serve } = await mountLostThenServed(AuditLog, () => ({
      per_page: 50,
      events: [
        {
          occurred_at: "2026-11-28T08:00:00Z",
          actor: "Hugo Perrin",
          action: "session.created",
          subject_type: null,
          before: null,
          after: null,
        },
      ],
      more: false,
      actions: ["session.created"],
      exportable: false,
    }));
    const retry = expectLoadFailed(wrapper, "Aucun événement.");
    serve();
    await retry.trigger("click");
    await flushPromises();
    expect(wrapper.find('[data-testid="load-failed"]').exists()).toBe(false);
    expect(wrapper.text()).toContain("Hugo Perrin");
  });
});
