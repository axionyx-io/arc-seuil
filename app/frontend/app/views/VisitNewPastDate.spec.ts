// Exigences couvertes : VIS-01. Lot après livraison (Axionyx, démo e33b6b0e, 08/12 15h16) : une visite datée du
// 05.01.2026 (passé) était acceptée « Visite enregistrée » sans rien dire. Le formulaire avertit dès que le JOUR choisi
// est passé dans le fuseau du site (jour comparé à l'heure du SERVEUR, jamais à l'horloge du poste) ; la visite reste
// enregistrable, et le message « Visite enregistrée. » le redit quand le serveur la dit datée du passé.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import VisitNew from "./VisitNew.vue";
import { api } from "@/lib/api";
import { createAppI18n } from "@/lib/i18n";
import { takePendingNotice } from "@/lib/notice";
import { useSessionStore } from "@/app/stores/session";
import type { AppContext } from "@/app/types";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const formData = {
  sites: [{ public_id: "s1", name: "Siège", time_zone: "Europe/Zurich", default: true }],
  visitor_types: [{ public_id: "vt1", name: "Visiteur", group_visit: false, announce_default: false }],
  approvers_reachable: true,
  host_choice: false,
  me: { login: "d.favre", name: "David Favre" },
  locales: ["fr"],
  default_locale: "fr",
  // 23:30 UTC le 08/12 = 00:30 le 09/12 à Zurich : « aujourd'hui » est le 09/12 pour le site.
  server_time: "2026-12-08T23:30:00.000Z",
};

async function mountForm(created: Record<string, unknown> = {}) {
  vi.mocked(api).mockImplementation(async (path: string, options?: { method?: string }) => {
    if (path === "/app/visits/new") return structuredClone(formData) as never;
    if (path === "/app/visits" && options?.method === "POST")
      return { visit: { public_id: "v1" }, ...created } as never;
    throw new Error(`inattendu : ${path}`);
  });
  const pinia = createPinia();
  setActivePinia(pinia);
  const session = useSessionStore();
  session.boot({
    user: { name: "David Favre" },
    tenant: { public_id: "t1", name: "Acme SA" },
    permissions: [],
    time_zone: "Europe/Zurich",
  } as unknown as AppContext);
  session.can = () => true;
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/:pathMatch(.*)*", component: { template: "<div />" } }],
  });
  await router.push("/visits/new");
  await router.isReady();
  const wrapper = mount(VisitNew, {
    attachTo: document.body,
    global: { plugins: [pinia, router, createAppI18n("fr")] },
  });
  await flushPromises();
  return wrapper;
}

describe("Nouvelle visite : date passée (relecture2 08/12 15h16)", () => {
  afterEach(() => {
    vi.mocked(api).mockReset();
    vi.useRealTimers();
    document.body.innerHTML = "";
  });

  it("avertit dès que le jour choisi est passé pour le site, d'après l'heure du serveur ; rien pour aujourd'hui ou demain", async () => {
    // Horloge du poste en avance d'un jour : seule l'heure du serveur compte.
    vi.useFakeTimers({ toFake: ["Date"], now: new Date("2026-12-09T23:30:00Z") });
    const wrapper = await mountForm();
    const date = wrapper.find("#visit-date");
    const warning = () => wrapper.find('[data-testid="visit-past-date"]');

    await date.setValue("2026-01-05");
    expect(warning().exists()).toBe(true);
    expect(warning().attributes("role")).toBe("status");
    expect(warning().text()).toBe(
      "Cette date est déjà passée (lundi 5 janvier 2026). Vérifiez-la : la visite peut tout de même être enregistrée, par exemple pour garder la trace d'une venue.",
    );
    expect(date.attributes("aria-describedby")).toBe("visit-past-date");

    await date.setValue("2026-12-08");
    expect(warning().exists()).toBe(true);

    for (const day of ["2026-12-09", "2026-12-10"]) {
      await date.setValue(day);
      expect(warning().exists(), day).toBe(false);
      expect(date.attributes("aria-describedby"), day).toBeUndefined();
    }
  });

  it("« Visite enregistrée. » redit la date passée quand le serveur la dit passée, et seulement alors", async () => {
    const wrapper = await mountForm({ scheduled_in_past: true });
    await wrapper.find("#visit-date").setValue("2026-01-05");
    const name = wrapper.findAll("input").find((i) => i.attributes("id")?.includes("last"));
    await name!.setValue("Curie");
    await wrapper.find("form").trigger("submit");
    await flushPromises();
    expect(takePendingNotice()).toBe(
      "Visite enregistrée. Attention : elle est datée du lundi 5 janvier 2026, un jour déjà passé.",
    );

    const again = await mountForm({ scheduled_in_past: false });
    await again.find("#visit-date").setValue("2026-12-10");
    const other = again.findAll("input").find((i) => i.attributes("id")?.includes("last"));
    await other!.setValue("Curie");
    await again.find("form").trigger("submit");
    await flushPromises();
    expect(takePendingNotice()).toBe("Visite enregistrée.");
  });
});
