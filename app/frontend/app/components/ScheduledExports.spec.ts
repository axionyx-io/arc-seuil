// Exigences couvertes : STA-06, §7.5 (scénario final sur la démo du 28/11, étape 14b) : « Envoyer maintenant
// (démonstration) » n'affichait rien pendant l'envoi (2,9 s observées, attente d'un verrou) ; l'utilisateur ne voyait pas
// que son clic était pris. Le bouton dit « Envoi en cours… » et se désactive jusqu'à la confirmation.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import ScheduledExports from "./ScheduledExports.vue";
import { createAppI18n } from "@/lib/i18n";
import { api, ApiError } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Exports programmés : envoi à la demande (démonstration)", () => {
  it("montre « Envoi en cours… » et désactive le bouton pendant l'envoi, puis la confirmation", async () => {
    const list = { scheduled_exports: [{ id: "e1", frequency: "weekly", site: null }], demo: true };
    let release: (value: unknown) => void = () => {};
    vi.mocked(api)
      .mockResolvedValueOnce(list as never)
      .mockImplementationOnce(() => new Promise((resolve) => (release = resolve)) as never)
      .mockResolvedValueOnce(list as never);
    const wrapper = mount(ScheduledExports, {
      props: { sites: [] },
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    const button = wrapper.get("[data-action=send-now]");
    await button.trigger("click");
    expect(button.text()).toContain("Envoi en cours");
    expect(button.attributes("disabled")).toBeDefined();
    release({ scheduled_export: {} });
    await flushPromises();
    expect(wrapper.get("[data-testid=scheduled-export] [data-testid=action-feedback]").text()).toContain(
      "Envoi anticipé",
    );
    expect(wrapper.get("[data-action=send-now]").attributes("disabled")).toBeUndefined();
  });

  // (ordre d'Axionyx du 28/11, lot C) : limite du serveur, 4e envoi en 10 minutes → 429 lisible.
  it("affiche la limite du serveur (429) avec le délai en minutes", async () => {
    const list = { scheduled_exports: [{ id: "e1", frequency: "weekly", site: null }], demo: true };
    vi.mocked(api)
      .mockReset()
      .mockResolvedValueOnce(list as never)
      .mockRejectedValueOnce(new ApiError(429, { error: "too_many_requests", retry_after: 600 }) as never);
    const wrapper = mount(ScheduledExports, {
      props: { sites: [] },
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    await wrapper.get("[data-action=send-now]").trigger("click");
    await flushPromises();
    expect(wrapper.get("[role=alert]").text()).toBe(
      "Trois envois anticipés au plus en 10 minutes : réessayez dans 10 min.",
    );
    expect(wrapper.get("[data-action=send-now]").attributes("disabled")).toBeUndefined();
  });
});
