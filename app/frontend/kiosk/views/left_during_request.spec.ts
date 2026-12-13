// Exigences couvertes : KIO-12 (consignes), VIS-11 (tâches), KIO-05 (règlement). Lot du 11/12 (revue de code 11:23, sonde de la revue de code
// reprise) : écran quitté PENDANT la requête, réponse (429 ou succès vide) arrivée ensuite : aucune requête ne repart,
// aucun écran n'est avancé.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createAppI18n } from "@/lib/i18n";
import { ApiError } from "@/lib/api";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import Safety from "./Safety.vue";
import Tasks from "./Tasks.vue";
import Policy from "./Policy.vue";

describe("429 arrivé après avoir quitté l'écran", () => {
  for (const [name, view, method] of [
    ["Safety", Safety, "loadSafety"],
    ["Tasks", Tasks, "loadTasks"],
    ["Policy", Policy, "loadPolicies"],
  ] as const) {
    it(`${name} : aucune requête ne repart`, async () => {
      vi.useFakeTimers();
      setActivePinia(createPinia());
      const store = useKioskStore();
      let reject!: (e: unknown) => void;
      const load = vi
        .spyOn(store, method)
        .mockImplementation(() => new Promise((_, r) => (reject = r)) as never);
      const wrapper = mount(view, { global: { plugins: [createAppI18n("fr")] } });
      expect(load).toHaveBeenCalledTimes(1);
      wrapper.unmount();
      const error = Object.assign(Object.create(ApiError.prototype), { status: 429 });
      reject(error);
      await flushPromises();
      await vi.advanceTimersByTimeAsync(11_000);
      const calls = load.mock.calls.length;
      vi.useRealTimers();
      expect(calls).toBe(1);
    });

    it(`${name} : réponse vide arrivée après coup, aucun écran avancé`, async () => {
      setActivePinia(createPinia());
      const store = useKioskStore();
      let resolve!: (v: unknown) => void;
      vi.spyOn(store, method).mockImplementation(() => new Promise((r) => (resolve = r)) as never);
      const advance = vi.spyOn(store, "advance").mockResolvedValue();
      const wrapper = mount(view, { global: { plugins: [createAppI18n("fr")] } });
      wrapper.unmount();
      resolve(method === "loadSafety" ? null : []);
      await flushPromises();
      expect(advance).not.toHaveBeenCalled();
    });
  }
});
