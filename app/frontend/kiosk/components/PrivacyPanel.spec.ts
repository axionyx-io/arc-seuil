import { beforeEach, describe, expect, it } from "vitest";
import { mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import PrivacyPanel from "./PrivacyPanel.vue";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { createAppI18n } from "@/lib/i18n";
import type { Translations } from "@/kiosk/types";

// Exigences couvertes : RGPD-03 (visiteur pré-annoncé : texte de confidentialité de l'entité sur le récapitulatif, en
// panneau ; contrôle qualité du 28/11, Axionyx 20h28).
function setup(privacy: Translations | undefined, locale: string) {
  setActivePinia(createPinia());
  const store = useKioskStore();
  store.boot({
    kiosk: null,
    site: { public_id: "s", name: "Siège", time_zone: "Europe/Zurich" },
    tenants: [
      {
        public_id: "acme",
        name: "Acme SA",
        colors: null,
        locales: ["fr", "de", "en"],
        default_locale: "fr",
        privacy,
      },
    ],
    locale: "fr",
  });
  store.tenantId = "acme";
  store.locale = locale;
  return mount(PrivacyPanel, { attachTo: document.body, global: { plugins: [createAppI18n(locale)] } });
}

describe("PrivacyPanel (RGPD-03, pré-annoncé)", () => {
  beforeEach(() => setActivePinia(createPinia()));

  it("montre la mention, ouvre le texte en panneau (comme texte), le ferme par Échap et rend le focus au bouton", async () => {
    const wrapper = setup(
      { fr: "Acme traite vos données.\n<b>DPO</b>", de: "Acme verarbeitet Ihre Daten." },
      "de",
    );
    expect(wrapper.find("[data-testid=privacy-mention]").text()).toBe(
      "Acme SA verarbeitet die Daten Ihres Besuchs.",
    );
    expect(wrapper.find("[data-testid=privacy-panel]").exists()).toBe(false);
    const opener = wrapper.find("[data-testid=privacy-open]");
    expect(opener.text()).toBe("Datenschutz");
    await opener.trigger("click");
    await new Promise((r) => setTimeout(r));
    expect(wrapper.emitted("open")).toHaveLength(1);
    const panel = wrapper.find("[data-testid=privacy-panel]");
    expect(panel.attributes("role")).toBe("dialog");
    expect(wrapper.find("[data-testid=privacy-panel-text]").text()).toBe("Acme verarbeitet Ihre Daten.");
    expect(document.activeElement).toBe(panel.element);
    await panel.trigger("keydown", { key: "Escape" });
    await new Promise((r) => setTimeout(r));
    expect(wrapper.find("[data-testid=privacy-panel]").exists()).toBe(false);
    expect(wrapper.emitted("close")).toHaveLength(1);
    expect(document.activeElement).toBe(opener.element);
    wrapper.unmount();
  });

  it("rend le HTML de l'entité comme texte et se replie sur le texte par défaut", async () => {
    const own = setup({ fr: "Acme : <b>DPO</b>" }, "en");
    await own.find("[data-testid=privacy-open]").trigger("click");
    expect(own.find("[data-testid=privacy-panel-text]").text()).toBe("Acme : <b>DPO</b>");
    expect(own.find("[data-testid=privacy-panel-text] b").exists()).toBe(false);
    own.unmount();
    const none = setup(undefined, "fr");
    await none.find("[data-testid=privacy-open]").trigger("click");
    expect(none.find("[data-testid=privacy-panel-text]").text()).toContain("Acme SA enregistre votre visite");
    await none.find("[data-testid=privacy-close]").trigger("click");
    expect(none.find("[data-testid=privacy-panel]").exists()).toBe(false);
    none.unmount();
  });
});
