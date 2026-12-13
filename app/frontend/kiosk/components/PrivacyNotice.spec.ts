import { beforeEach, describe, expect, it } from "vitest";
import { mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import PrivacyNotice from "./PrivacyNotice.vue";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { createAppI18n } from "@/lib/i18n";
import type { Translations } from "@/kiosk/types";

// Exigences couvertes : RGPD-03 (information du visiteur au kiosque : texte de confidentialité par entité).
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
        locales: ["fr", "de"],
        default_locale: "fr",
        privacy,
      },
    ],
    locale: "fr",
  });
  store.tenantId = "acme";
  store.locale = locale;
  return mount(PrivacyNotice, { global: { plugins: [createAppI18n(locale)] } });
}

describe("PrivacyNotice (RGPD-03)", () => {
  beforeEach(() => setActivePinia(createPinia()));

  it("ouvre le texte de l'entité dans la langue du visiteur, comme texte et non comme HTML", async () => {
    const wrapper = setup(
      { fr: "Acme traite vos données.\n<b>Contact</b> : accueil", de: "Acme verarbeitet Ihre Daten." },
      "de",
    );
    expect(wrapper.find("[data-testid=privacy-text]").exists()).toBe(false);
    const toggle = wrapper.find("button");
    expect(toggle.attributes("aria-expanded")).toBe("false");
    await toggle.trigger("click");
    expect(toggle.attributes("aria-expanded")).toBe("true");
    expect(wrapper.find("[data-testid=privacy-text]").text()).toBe("Acme verarbeitet Ihre Daten.");
    const fr = setup({ fr: "Acme traite vos données.\n<b>Contact</b> : accueil" }, "fr");
    await fr.find("button").trigger("click");
    expect(fr.find("[data-testid=privacy-text]").text()).toContain("<b>Contact</b>");
    expect(fr.find("b").exists()).toBe(false);
  });

  it("se replie sur la langue par défaut de l'entité, puis sur le texte par défaut s'il n'y en a aucun", async () => {
    const fallback = setup({ fr: "Texte Acme" }, "de");
    await fallback.find("button").trigger("click");
    expect(fallback.find("[data-testid=privacy-text]").text()).toBe("Texte Acme");
    const none = setup(undefined, "fr");
    await none.find("button").trigger("click");
    expect(none.find("[data-testid=privacy-text]").text()).toContain("Acme SA enregistre votre visite");
  });
});
