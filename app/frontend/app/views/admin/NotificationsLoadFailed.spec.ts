// Exigences couvertes : DISP-02, §7.5, INT-03 (décision d'Axionyx du 28/11, lot C) : « Envois » dont la lecture est
// perdue ne dit pas « Aucun envoi » sous le message d'erreur ; « Réponse non reçue » et « Réessayer », qui relit la liste.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises } from "@vue/test-utils";
import Notifications from "./Notifications.vue";
import { api } from "@/lib/api";
import { expectLoadFailed, mountLostThenServed } from "@/lib/load_failed_testing";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Envois : réponse perdue (DISP-02)", () => {
  afterEach(() => {
    vi.mocked(api).mockReset();
    document.body.innerHTML = "";
  });

  it("dit « Réponse non reçue » au lieu d'« Aucun envoi », puis « Réessayer » affiche les envois", async () => {
    const { wrapper, serve } = await mountLostThenServed(Notifications, () => ({
      notifications: [
        {
          template: "host_mailer.visitor_arrived",
          status: "sent",
          attempts: 1,
          channel: "email",
          recipient: "d•••@acme.example",
          error: null,
          created_at: "2026-11-28T08:00:00Z",
          sent_at: "2026-11-28T08:00:05Z",
          simulated: false,
        },
      ],
      more: false,
      counts: { sent: 1 },
    }));
    const retry = expectLoadFailed(wrapper, "Aucun envoi.");
    serve();
    await retry.trigger("click");
    await flushPromises();
    expect(wrapper.find('[data-testid="load-failed"]').exists()).toBe(false);
    expect(wrapper.text()).toContain("d•••@acme.example");
  });
});
