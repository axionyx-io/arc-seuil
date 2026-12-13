// Exigences couvertes : KIO-14, V2-5 (Axionyx 02/12 : « on enlève le timer … après cinq minutes … sans l'afficher ») ;
// contrôle du code du lot A par Axionyx (majeur 3, tranché par Axionyx) : le QR « Continuer sur mon téléphone » se
// fermait seul après 60 s. Il reste jusqu'à « Fermer » ou au retour à l'accueil après 5 min sans geste (minuteur unique
// du store), sans aucun compte à rebours.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import RemoteQr from "./RemoteQr.vue";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("RemoteQr (KIO-14, V2-5)", () => {
  afterEach(() => vi.useRealTimers());

  it("reste ouvert après 60 s, sans chiffre, et se ferme au retour à l'accueil du minuteur unique", async () => {
    vi.useFakeTimers();
    setActivePinia(createPinia());
    const store = useKioskStore();
    vi.mocked(api).mockResolvedValue({ qr: "data:image/svg+xml;base64,PHN2Zy8+" } as never);
    const wrapper = mount(RemoteQr, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    await vi.advanceTimersByTimeAsync(4 * 60_000 + 50_000); // 4 min 50 s
    expect(wrapper.emitted("close")).toBeUndefined();
    expect(wrapper.text()).not.toMatch(/\(\d+\)|\d+\s*s\b/);
    store.home(); // retour à l'accueil (5 min sans geste, ou réseau coupé) : le QR se ferme avec la saisie
    await flushPromises();
    expect(wrapper.emitted("close")).toHaveLength(1);
  });
});
