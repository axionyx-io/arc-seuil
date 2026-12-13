// Exigences couvertes : KIO-14, V2-3 ; décision d'Axionyx de 00h05 : sur le téléphone (session sans contact), « J'ai un
// rendez-vous » n'a aucun champ e-mail ni caméra ; il explique le lien ou le QR de l'invitation et offre « Je n'ai pas mon
// invitation » vers le parcours d'un nouveau visiteur. À la tablette, rien ne change.
import { describe, expect, it } from "vitest";
import { mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import Expected from "./Expected.vue";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { createAppI18n } from "@/lib/i18n";

const context = (remote: boolean) => ({
  kiosk: { public_id: "k", name: "Tablette" },
  site: { public_id: "s", name: "Siège", time_zone: "Europe/Zurich" },
  tenants: [
    {
      public_id: "acme",
      name: "Acme SA",
      colors: null,
      locales: ["fr", "de", "en"],
      default_locale: "fr",
      visitor_types: [
        {
          public_id: "t",
          key: "visitor",
          name_i18n: { fr: "Visiteur" },
          flow: ["identity", "summary"],
          fields: [],
        },
      ],
    },
  ],
  locale: "fr",
  remote: remote ? { token: "x", expires_at: "2099-01-01T00:00:00Z" } : null,
});

describe("J'ai un rendez-vous sur le téléphone (KIO-14, V2-3)", () => {
  it.each([
    [
      "fr",
      "Ouvrez le lien de votre invitation reçu par e-mail, ou scannez son QR code à la tablette d'accueil.",
      "Je n'ai pas mon invitation",
    ],
    [
      "de",
      "Öffnen Sie den Link Ihrer Einladung aus der E-Mail oder scannen Sie ihren QR-Code am Empfangstablet.",
      "Ich habe meine Einladung nicht",
    ],
    [
      "en",
      "Open the link in your invitation email, or scan its QR code at the reception tablet.",
      "I don't have my invitation",
    ],
  ])(
    "en %s : explication, aucun champ e-mail ni caméra, bouton vers le nouveau visiteur",
    async (locale, text, button) => {
      setActivePinia(createPinia());
      const store = useKioskStore();
      store.boot(context(true) as never);
      store.chooseAction("announced");
      const wrapper = mount(Expected, {
        global: { plugins: [createAppI18n(locale)], stubs: { QrScanner: true } },
      });
      expect(wrapper.get("[data-testid='remote-appointment']").text()).toContain(text);
      expect(wrapper.find("input[type=email]").exists()).toBe(false);
      expect(wrapper.find("qr-scanner-stub").exists()).toBe(false);
      const go = wrapper.findAll("button").find((b) => b.text() === button);
      await go!.trigger("click");
      expect(store.action).toBe("unannounced");
    },
  );

  it("à la tablette : caméra et champ e-mail, comme avant", () => {
    setActivePinia(createPinia());
    const store = useKioskStore();
    store.boot(context(false) as never);
    store.chooseAction("announced");
    const wrapper = mount(Expected, {
      global: { plugins: [createAppI18n("fr")], stubs: { QrScanner: true } },
    });
    expect(wrapper.find("input[type=email]").exists()).toBe(true);
    expect(wrapper.find("[data-testid='remote-appointment']").exists()).toBe(false);
  });
});
