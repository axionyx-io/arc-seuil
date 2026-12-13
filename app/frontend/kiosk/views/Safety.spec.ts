// Exigences couvertes : KIO-12 (vidéo courte regardée jusqu'au bout avant de continuer, déclarée avec l'arrivée).
import { afterEach, describe, expect, it, vi } from "vitest";
import { enableAutoUnmount, flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import Safety from "./Safety.vue";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { createAppI18n } from "@/lib/i18n";

// Chaque montage est démonté à la fin de son test : KioskFrame annule alors son minuteur de resserrement (20 ms) ;
// sans cela il tombait après la fin de jsdom (« cancelAnimationFrame is not defined », Vitest rc 1 une fois sur 4,
// relevé de la revue de code du 11/12 11:09 sur 9c29e584).
enableAutoUnmount(afterEach);

describe("Safety (KIO-12)", () => {
  it("garde « Continuer » inactif tant que la vidéo n'est pas finie, et maintient la tablette éveillée pendant la lecture", async () => {
    setActivePinia(createPinia());
    const store = useKioskStore();
    store.boot({
      kiosk: null,
      site: { public_id: "s", name: "Siège", time_zone: "Europe/Zurich" },
      tenants: [{ public_id: "acme", name: "Acme SA", colors: null, locales: ["fr"], default_locale: "fr" }],
      locale: "fr",
    });
    store.chooseTenant("acme");
    vi.spyOn(store, "loadSafety").mockImplementation(async () => {
      store.safety = { text: "Gilet jaune obligatoire.", video: "/kiosk/safety/video?v=1" };
      return store.safety;
    });
    const advance = vi.spyOn(store, "advance").mockResolvedValue();
    const touch = vi.spyOn(store, "touch");
    const wrapper = mount(Safety, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();

    expect(wrapper.get("[data-testid='safety-text']").text()).toBe("Gilet jaune obligatoire.");
    const video = wrapper.get("[data-testid='safety-video']");
    expect(video.attributes()).not.toHaveProperty("autoplay");
    const confirm = wrapper.get("[data-testid='safety-confirm']");
    expect(confirm.attributes()).toHaveProperty("disabled");
    await video.trigger("timeupdate");
    expect(touch).toHaveBeenCalled();
    await video.trigger("ended");
    expect(confirm.attributes()).not.toHaveProperty("disabled");
    await confirm.trigger("click");
    expect(store.safetyViewed).toBe(true);
    expect(advance).toHaveBeenCalled();
  });

  // V2 point 15 : consignes en contenu riche, HTML de notre rendu serveur assaini ; un texte seul reste du texte.
  it("montre le HTML du rendu serveur (mise en forme), et un texte seul comme texte, jamais interprété", async () => {
    setActivePinia(createPinia());
    const store = useKioskStore();
    store.boot({
      kiosk: null,
      site: { public_id: "s", name: "Siège", time_zone: "Europe/Zurich" },
      tenants: [{ public_id: "acme", name: "Acme SA", colors: null, locales: ["fr"], default_locale: "fr" }],
      locale: "fr",
    });
    store.chooseTenant("acme");
    const load = vi.spyOn(store, "loadSafety").mockImplementation(async () => {
      store.safety = {
        text: "Gilet jaune obligatoire.",
        html: '<div class="rt"><p><strong>Gilet jaune</strong> obligatoire.</p></div>',
        video: null,
      };
      return store.safety;
    });
    let wrapper = mount(Safety, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    expect(wrapper.get("[data-testid='safety-text'] strong").text()).toBe("Gilet jaune");
    expect(wrapper.get("[data-testid='safety-text']").classes()).toContain("kiosk-rich");
    wrapper.unmount();

    load.mockImplementation(async () => {
      store.safety = { text: "Pas de <b>balise</b>.", video: null };
      return store.safety;
    });
    wrapper = mount(Safety, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    expect(wrapper.get("[data-testid='safety-text']").text()).toBe("Pas de <b>balise</b>.");
    expect(wrapper.find("[data-testid='safety-text'] b").exists()).toBe(false);
  });

  it("passe à l'écran suivant quand les consignes ne sont pas dues", async () => {
    setActivePinia(createPinia());
    const store = useKioskStore();
    vi.spyOn(store, "loadSafety").mockResolvedValue(null);
    const advance = vi.spyOn(store, "advance").mockResolvedValue();
    mount(Safety, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    expect(advance).toHaveBeenCalled();
  });
});
