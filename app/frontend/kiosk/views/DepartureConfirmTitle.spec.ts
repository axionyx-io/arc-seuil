// Exigences couvertes : KIO-07, §7.5 (tour du CDC du 28/11, lot B) : à la borne, l'écran de confirmation du départ
// (personne trouvée par son nom) gardait le titre « Présentez votre QR code de sortie » alors que la caméra n'y est plus ;
// il dit « Confirmez votre départ » (FR, DE, EN), le titre du QR reste sur l'écran de la caméra. V2-3/V2-4 :
// la personne est retrouvée par son e-mail exact (plus par son nom) et l'écran de confirmation la salue (« Au revoir
// Madame Curie », à l'au revoir) ; avant la confirmation, « Marie C. » seulement (décision de 22h00) ; aucune requête avant
// « Valider ».
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import Departure from "./Departure.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Borne, départ : titre de l'écran de confirmation (KIO-07)", () => {
  afterEach(() => vi.useRealTimers());

  it.each([
    ["fr", "Présentez votre QR code de sortie", "Confirmez votre départ"],
    ["de", "Zeigen Sie Ihren QR-Code für den Ausgang", "Bestätigen Sie Ihre Abreise"],
    ["en", "Show your departure QR code", "Confirm your departure"],
  ])(
    "en %s : titre du QR avec la caméra, titre de confirmation ensuite",
    async (locale, qrTitle, confirmTitle) => {
      vi.useFakeTimers();
      setActivePinia(createPinia());
      vi.mocked(api).mockResolvedValue({ candidates: [{ ref: "t1", label: "Marie C." }] } as never);
      const wrapper = mount(Departure, {
        attachTo: document.body,
        global: { plugins: [createAppI18n(locale)], stubs: { QrScanner: true } },
      });
      expect(wrapper.get("h1").text()).toBe(qrTitle);
      await wrapper.get("#departure-email").setValue("marie.curie@exemple.ch");
      vi.advanceTimersByTime(1000);
      expect(api).not.toHaveBeenCalled(); // rien ne part pendant la frappe
      await wrapper.get("[data-testid='email-form']").trigger("submit");
      await flushPromises();
      expect(wrapper.find("[data-testid='departure-confirm']").exists()).toBe(true);
      expect(wrapper.get("h1").text()).toBe(confirmTitle);
      // Décision de 22h00 : prénom et initiale seulement avant la confirmation.
      expect(wrapper.get("[data-testid='departure-confirm']").text()).toContain("Marie C.");
      expect(wrapper.get("[data-testid='departure-confirm']").text()).not.toContain("Curie");
      vi.mocked(api).mockClear();
      wrapper.unmount();
    },
  );
});
