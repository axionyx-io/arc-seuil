import { afterEach, describe, expect, it, vi } from "vitest";
import { mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import Summary from "./Summary.vue";
import { INACTIVITY_SECONDS, useKioskStore } from "@/kiosk/stores/kiosk";
import { createAppI18n } from "@/lib/i18n";

// V2-5 (Axionyx 02/12 : « on enlève le timer … cette notion de terminer 15 secondes, ça ne va pas ») : le récapitulatif
// reste jusqu'à « Terminer » ou jusqu'au retour de la coquille après 5 min SANS GESTE (minuteur unique du store) ; aucun
// chiffre ne décompte. KIO-06 (retour après 15 s) est contredite par la V2.
describe("Summary (KIO-06 révisée par V2-5)", () => {
  afterEach(() => vi.useRealTimers());

  it("affiche hôte, consignes, QR de sortie et texte de fin, reste affiché sans compte à rebours, « Terminer » efface tout", async () => {
    vi.useFakeTimers();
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
          locales: ["fr"],
          default_locale: "fr",
          theme: { colors: {}, texts: { farewell: { fr: "À bientôt chez Acme" } }, assets: {} },
        },
      ],
      locale: "fr",
    });
    store.values = { last_name: "Curie" };
    store.result = {
      check_in: { public_id: "c1" },
      host: { name: "David Favre", notified: true },
      waiting_area: "Salon",
      instructions: "Badge visible",
      departure_qr: "data:image/svg+xml;base64,PHN2Zy8+",
      preview: false,
    };
    store.screen = "summary";
    const wrapper = mount(Summary, { global: { plugins: [createAppI18n("fr")] } });
    expect(wrapper.text()).toContain("David Favre est prévenu·e");
    expect(wrapper.find("[data-testid=instructions]").text()).toBe("Badge visible");
    expect(wrapper.find("[data-testid=farewell]").text()).toBe("À bientôt chez Acme");
    expect(wrapper.find("[data-testid=departure-qr]").attributes("src")).toMatch(/^data:image\/svg\+xml/);
    vi.advanceTimersByTime((INACTIVITY_SECONDS - 10) * 1000); // 4 min 50 s : aucun retour propre à l'écran
    expect(store.screen).toBe("summary");
    expect(wrapper.find("[data-testid=summary-finish]").text()).toBe("Terminer");
    expect(wrapper.text()).not.toMatch(/\(\d+\)/);
    await wrapper.find("[data-testid=summary-finish]").trigger("click");
    expect([store.screen, store.values, store.result]).toEqual(["welcome", {}, null]);
  });

  it("annonce le Wi-Fi envoyé par e-mail (NOT-03, écart KIO-06 refermé) et rien pour une simulation", () => {
    setActivePinia(createPinia());
    const store = useKioskStore();
    store.result = {
      check_in: { public_id: "c1" },
      host: { name: "David Favre", notified: true },
      waiting_area: null,
      instructions: null,
      departure_qr: "data:image/svg+xml;base64,PHN2Zy8+",
      preview: false,
      wifi: { mode: "email", url: null },
      label_url: "/kiosk/label?token=t",
    };
    const wrapper = mount(Summary, { global: { plugins: [createAppI18n("fr")] } });
    expect(wrapper.find("[data-testid=wifi-sent]").text()).toContain("envoyé par e-mail");
    expect(wrapper.find("[data-testid=print-label]").attributes("href")).toBe("/kiosk/label?token=t");
    store.result = { ...store.result, wifi: null, label_url: null };
    const plain = mount(Summary, { global: { plugins: [createAppI18n("fr")] } });
    expect(plain.find("[data-testid=wifi-sent]").exists()).toBe(false);
    expect(plain.find("[data-testid=print-label]").exists()).toBe(false);
  });

  // V2 point 15 : consigne de badge en HTML de notre rendu serveur assaini ; un texte seul reste du texte.
  it("montre la consigne de badge mise en forme (HTML du serveur), et un texte seul jamais interprété", () => {
    setActivePinia(createPinia());
    const store = useKioskStore();
    const base = {
      check_in: { public_id: "c1" },
      host: { name: "David Favre", notified: true },
      waiting_area: null,
      instructions: null,
      departure_qr: "data:image/svg+xml;base64,PHN2Zy8+",
      preview: false,
    };
    store.result = {
      ...base,
      badge_instructions: "Badge visible.",
      badge_instructions_html: '<div class="rt"><p><strong>Badge</strong> visible.</p></div>',
    };
    const rich = mount(Summary, { global: { plugins: [createAppI18n("fr")] } });
    expect(rich.get("[data-testid=badge-instructions] strong").text()).toBe("Badge");
    store.result = { ...base, badge_instructions: "Badge <b>visible</b>." };
    const plain = mount(Summary, { global: { plugins: [createAppI18n("fr")] } });
    expect(plain.get("[data-testid=badge-instructions]").text()).toBe("Badge <b>visible</b>.");
    expect(plain.find("[data-testid=badge-instructions] b").exists()).toBe(false);
  });

  it("affiche l'accès Wi-Fi d'un visiteur sans adresse dès qu'il est prêt (Q-L2-4)", async () => {
    vi.useFakeTimers();
    setActivePinia(createPinia());
    const store = useKioskStore();
    const responses = [
      { status: "pending" },
      { status: "ready", ssid: "Acme-Guest", password: "p", qr: "data:x" },
    ];
    const fetchMock = vi.fn(async () => new Response(JSON.stringify(responses.shift()), { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    store.result = {
      check_in: { public_id: "c1" },
      host: { name: "David Favre", notified: true },
      waiting_area: null,
      instructions: null,
      departure_qr: "data:image/svg+xml;base64,PHN2Zy8+",
      preview: false,
      wifi: { mode: "screen", url: "/kiosk/wifi?token=t" },
    };
    const wrapper = mount(Summary, { global: { plugins: [createAppI18n("fr")] } });
    await vi.advanceTimersByTimeAsync(2100);
    expect(wrapper.find("[data-testid=wifi-screen]").text()).toContain("Acme-Guest");
    expect(fetchMock).toHaveBeenCalledTimes(2);
    await vi.advanceTimersByTimeAsync(4000);
    expect(fetchMock).toHaveBeenCalledTimes(2); // plus d'interrogation une fois l'accès affiché
    vi.unstubAllGlobals();
  });

  // Axionyx, 29/11 02h13, puis V2-5 : défiler ou toucher la zone (doigt, molette, clavier) est un geste ; il remet à zéro
  // le minuteur UNIQUE de 5 min (store.lastActivityAt), sans aucun chiffre affiché.
  it("compte chaque geste dans la zone du récapitulatif comme une activité du minuteur unique", async () => {
    vi.useFakeTimers();
    setActivePinia(createPinia());
    const store = useKioskStore();
    store.boot({
      kiosk: null,
      site: { public_id: "s", name: "Siège", time_zone: "Europe/Zurich" },
      tenants: [{ public_id: "acme", name: "Acme SA", colors: null, locales: ["fr"], default_locale: "fr" }],
      locale: "fr",
    });
    store.result = {
      check_in: { public_id: "c1" },
      host: { name: "David Favre", notified: true },
      waiting_area: null,
      instructions: "Consignes longues",
      departure_qr: "data:image/svg+xml;base64,PHN2Zy8+",
      preview: false,
    };
    store.screen = "summary";
    const wrapper = mount(Summary, { global: { plugins: [createAppI18n("fr")] } });
    const zone = wrapper.find("[data-testid=summary]");
    for (const event of ["scroll", "keydown", "touchstart", "wheel"]) {
      await vi.advanceTimersByTimeAsync(200_000);
      expect(store.inactive()).toBe(false);
      await zone.trigger(event);
      expect(Date.now() - store.lastActivityAt).toBe(0);
    }
    await vi.advanceTimersByTimeAsync(INACTIVITY_SECONDS * 1000);
    expect(store.inactive()).toBe(true);
    expect(wrapper.find("[data-testid=summary-finish]").text()).toBe("Terminer");
  });
});
