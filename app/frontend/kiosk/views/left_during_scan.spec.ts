// Exigences couvertes : KIO-07 (départ), KIO-03 (rendez-vous). Lot du 11/12 (revue de code 11:23, Axionyx 12h24 et 12h27) : QR
// lu, écran quitté PENDANT la requête, 429 arrivé ensuite : la relance unique (singleRetry) ne part plus après le
// démontage ; aucun départ ni aucune recherche ne repart, et une réponse tardive n'a aucun effet. Cas e-mail repris de
// la sonde de la revue de code (sonde_course_departure_expected, 11:30).
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createAppI18n } from "@/lib/i18n";
import { ApiError } from "@/lib/api";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import QrScanner from "@/kiosk/components/QrScanner.vue";
import EmailField from "@/kiosk/components/EmailField.vue";
import Departure from "./Departure.vue";
import Expected from "./Expected.vue";

const pending: Array<{ resolve: (v: unknown) => void; reject: (e: unknown) => void }> = [];
const api = vi.fn(() => new Promise((resolve, reject) => pending.push({ resolve, reject })));
vi.mock("@/lib/api", async (original) => ({
  ...(await original<typeof import("@/lib/api")>()),
  api: (...args: unknown[]) => api(...(args as [])),
}));

const context = {
  kiosk: { public_id: "k", name: "Tablette" },
  site: { public_id: "s", name: "Siège", time_zone: "Europe/Zurich" },
  tenants: [
    {
      public_id: "acme",
      name: "Acme SA",
      colors: null,
      locales: ["fr"],
      default_locale: "fr",
      visitor_types: [],
    },
  ],
  locale: "fr",
  remote: null,
};

function mountScreen(view: typeof Departure | typeof Expected) {
  setActivePinia(createPinia());
  const store = useKioskStore();
  store.boot(context as never);
  store.chooseTenant("acme");
  const touch = vi.spyOn(store, "touch");
  const wrapper = mount(view, {
    global: { plugins: [createAppI18n("fr")], stubs: { QrScanner: true, EmailField: true } },
  });
  return { wrapper, touch };
}

describe("QR lu puis écran quitté pendant la requête (Departure, Expected)", () => {
  afterEach(() => {
    vi.useRealTimers();
    api.mockClear();
    pending.length = 0;
  });

  for (const [name, view] of [
    ["Départ", Departure],
    ["Rendez-vous", Expected],
  ] as const) {
    it(`${name} : 429 arrivé après coup, aucune relance (la requête ne repart pas)`, async () => {
      vi.useFakeTimers();
      const { wrapper } = mountScreen(view);
      wrapper.findComponent(QrScanner).vm.$emit("decoded", "jeton-signe");
      await flushPromises();
      expect(api).toHaveBeenCalledTimes(1);
      wrapper.unmount();
      pending[0].reject(new ApiError(429, { retry_after: 1 }, 1));
      await flushPromises();
      await vi.advanceTimersByTimeAsync(11_000);
      expect(api).toHaveBeenCalledTimes(1);
    });

    it(`${name} : adresse e-mail, 429 arrivé après coup, aucune requête ne repart`, async () => {
      vi.useFakeTimers();
      const { wrapper } = mountScreen(view);
      wrapper.findComponent(EmailField).vm.$emit("submit", "a@exemple.example");
      await flushPromises();
      expect(api).toHaveBeenCalledTimes(1);
      wrapper.unmount();
      pending[0].reject(new ApiError(429, { retry_after: 1 }, 1));
      await flushPromises();
      await vi.advanceTimersByTimeAsync(70_000);
      expect(api).toHaveBeenCalledTimes(1);
    });

    it(`${name} : réponse arrivée après coup, aucun effet (ni geste compté, ni autre requête)`, async () => {
      const { wrapper, touch } = mountScreen(view);
      wrapper.findComponent(QrScanner).vm.$emit("decoded", "jeton-signe");
      await flushPromises();
      wrapper.unmount();
      touch.mockClear();
      pending[0].resolve({ left: true, candidates: [] });
      await flushPromises();
      expect(touch).not.toHaveBeenCalled();
      expect(api).toHaveBeenCalledTimes(1);
    });
  }
});
