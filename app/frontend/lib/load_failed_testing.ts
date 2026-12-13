// Outils de spec (DISP-02, lot C du 28/11) : monter un écran du back-office dont la première lecture est PERDUE
// (NetworkError), puis vérifier « Réponse non reçue » et « Réessayer ». Utilisé par les specs *LoadFailed*.spec.ts.
import { expect, vi } from "vitest";
import { flushPromises, mount, type VueWrapper } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import type { Component } from "vue";
import { createAppI18n } from "@/lib/i18n";
import { api, NetworkError } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
import type { AppContext } from "@/app/types";

export async function mountLostThenServed(component: Component, served: (path: string) => unknown) {
  let lost = true;
  vi.mocked(api).mockImplementation(async (path: string) => {
    if (lost) throw new NetworkError("Failed to fetch");
    return structuredClone(served(path)) as never;
  });
  const pinia = createPinia();
  setActivePinia(pinia);
  const session = useSessionStore();
  session.boot({
    user: { name: "Hugo Perrin" },
    tenant: { public_id: "t1", name: "Acme SA" },
    permissions: [],
    time_zone: "Europe/Zurich",
  } as unknown as AppContext);
  session.can = () => true;
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/:pathMatch(.*)*", component: { template: "<div />" } }],
  });
  await router.push("/");
  await router.isReady();
  const wrapper = mount(component, {
    attachTo: document.body,
    global: { plugins: [pinia, router, createAppI18n("fr")], stubs: { InvitationsPanel: true } },
  });
  await flushPromises();
  return {
    wrapper,
    serve() {
      lost = false;
    },
  };
}

// L'alerte est là, avec « Réessayer » ; le texte « vide » de la liste n'y est pas.
export function expectLoadFailed(wrapper: VueWrapper<unknown>, emptyText: string) {
  const alert = wrapper.find('[data-testid="load-failed"]');
  expect(alert.exists(), "alerte « Réponse non reçue »").toBe(true);
  expect(alert.attributes("role")).toBe("alert");
  expect(alert.text()).toContain("Réponse non reçue");
  expect(alert.text()).toContain("Vérifiez la connexion");
  expect(wrapper.text()).not.toContain(emptyText);
  const retry = alert.findAll("button").find((b) => b.text() === "Réessayer");
  expect(retry, "bouton « Réessayer »").toBeTruthy();
  return retry!;
}
