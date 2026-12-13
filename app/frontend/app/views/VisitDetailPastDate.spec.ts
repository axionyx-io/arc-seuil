// Exigences couvertes : VIS-08. Lot après livraison (Axionyx 09/12 08:42Z puis 08:46Z) : le serveur refuse de déplacer une
// visite plus d'une heure dans le passé ; la fiche le dit sous la date dès que la DATE change vers un jour passé du site
// (heure du SERVEUR, jamais l'horloge du poste), rien quand la date ne change pas (visite déjà passée dont on corrige le
// motif). Le seul déplacement accepté vers un jour passé (moins d'une heure, par-dessus minuit) est redit après.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import VisitDetail from "./VisitDetail.vue";
import { api, ApiError, setThrottledMessage } from "@/lib/api";
import { createAppI18n } from "@/lib/i18n";
import { useSessionStore } from "@/app/stores/session";
import type { AppContext } from "@/app/types";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

function detail(scheduledAt: string) {
  return {
    public_id: "v1",
    scheduled_at: scheduledAt,
    duration_min: 60,
    status: "expected",
    late: false,
    site: "Siège",
    time_zone: "Europe/Zurich",
    visitor_type: "Visiteur",
    host: "David Favre",
    participants_count: 1,
    visitors: [{ name: "Marie Curie", company: null, status: "expected" }],
    series: false,
    purpose: "Audit",
    own: true,
    host_login: "d.favre",
    can_change: true,
    can_invite: false,
    host_choice: false,
    questionnaires: [],
    visitor_links: [],
    languages: [],
    locales: [],
    badges: [],
    // 22:30 UTC le 22/10 = 00:30 le 23/10 à Zurich : « aujourd'hui » est le 23/10 pour le site.
    server_time: "2026-10-22T22:30:00.000Z",
    past_tolerance_min: 60,
  };
}

const refusalText = "Une visite ne peut pas être déplacée dans le passé.";
const refusal = { error: "invalid", fields: { scheduled_at: refusalText }, details: [refusalText] };

async function mountDetail(moved: Record<string, unknown> = {}, refuse: boolean | ApiError = false) {
  vi.mocked(api).mockImplementation(async (path: string, options?: { method?: string }) => {
    if (options?.method === "PATCH" && refuse instanceof ApiError) throw refuse;
    if (options?.method === "PATCH" && refuse) throw new ApiError(422, refusal);
    if (options?.method === "PATCH")
      return { visit: detail("2026-10-20T10:00:00+02:00"), changed: 1, notified: true, ...moved } as never;
    if (path === "/app/visits/v1") return { visit: detail("2026-10-01T10:00:00+02:00") } as never;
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
    // « Retour aux visites » (RouterLink vers /visits) : route connue du routeur de test (lot RELIQUAT R3, aucun
    // « [Vue Router warn] No match found » dans la sortie de Vitest).
    routes: [
      { path: "/visits", component: { template: "<div />" } },
      { path: "/visits/:id", component: { template: "<div />" } },
    ],
  });
  await router.push("/visits/v1");
  await router.isReady();
  const wrapper = mount(VisitDetail, {
    attachTo: document.body,
    global: { plugins: [pinia, router, createAppI18n("fr")] },
  });
  await flushPromises();
  return wrapper;
}

describe("Fiche de visite : modification vers un jour passé", () => {
  // Lot RELIQUAT R3 : aucun avertissement de Vue Router (route inconnue du routeur de test), jamais masqué : l'espion
  // laisse passer chaque avertissement à la console et l'exemple échoue s'il en voit un.
  let warn: ReturnType<typeof vi.spyOn>;
  beforeEach(() => {
    const original = console.warn.bind(console);
    warn = vi.spyOn(console, "warn").mockImplementation((...args: unknown[]) => original(...args));
  });
  afterEach(() => {
    const routerWarnings = warn.mock.calls.filter((args: unknown[]) =>
      String(args[0]).includes("[Vue Router warn]"),
    );
    warn.mockRestore();
    expect(routerWarnings, "avertissements de Vue Router").toEqual([]);
    setThrottledMessage(undefined);
    vi.mocked(api).mockReset();
    vi.useRealTimers();
    document.body.innerHTML = "";
  });

  it("avertit seulement quand la DATE change vers un jour passé du site, d'après l'heure du serveur", async () => {
    // Horloge du poste en avance d'un mois : seule l'heure du serveur compte.
    vi.useFakeTimers({ toFake: ["Date"], now: new Date("2026-11-23T10:00:00Z") });
    const wrapper = await mountDetail();
    const date = wrapper.find("#edit-date");
    const warning = () => wrapper.find('[data-testid="visit-past-date"]');

    // Visite déjà passée (01/10) chargée telle quelle : on corrige le motif, rien à dire.
    expect((date.element as HTMLInputElement).value).toBe("2026-10-01");
    await wrapper.find("#edit-purpose").setValue("Nom corrigé");
    await wrapper.find("#edit-time").setValue("15:00");
    expect(warning().exists()).toBe(false);

    await date.setValue("2026-10-20");
    expect(warning().exists()).toBe(true);
    expect(warning().attributes("role")).toBe("status");
    expect(warning().text()).toBe(
      "Cette date est déjà passée (mardi 20 octobre 2026) : une visite ne peut pas être déplacée dans le passé.",
    );
    expect(date.attributes("aria-describedby")).toBe("edit-past-date");

    await date.setValue("2026-10-22");
    expect(warning().exists(), "veille du site").toBe(true);

    for (const day of ["2026-10-23", "2026-10-24", "2026-10-01"]) {
      await date.setValue(day);
      expect(warning().exists(), day).toBe(false);
      expect(date.attributes("aria-describedby"), day).toBeUndefined();
    }
  });

  // tp-m1 (revue de code af22df3f, Axionyx 08:53Z) : la fiche dit ce que dira le serveur. Maintenant 00:30 à Zurich,
  // tolérance 60 min : le serveur accepte jusqu'à 23:30 la veille (incluse) et refuse avant.
  it("de part et d'autre de la tolérance du serveur : « datée d'un jour passé » si accepté, « ne peut pas » si refusé", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: new Date("2026-11-23T10:00:00Z") });
    const wrapper = await mountDetail();
    const warning = () => wrapper.find('[data-testid="visit-past-date"]');
    await wrapper.find("#edit-date").setValue("2026-10-22");
    const accepted = "Attention : elle est datée du jeudi 22 octobre 2026, un jour déjà passé.";
    const refused =
      "Cette date est déjà passée (jeudi 22 octobre 2026) : une visite ne peut pas être déplacée dans le passé.";
    for (const [time, text] of [
      ["23:45", accepted],
      ["23:30", accepted],
      ["23:29", refused],
      ["10:00", refused],
    ]) {
      await wrapper.find("#edit-time").setValue(time);
      expect(warning().text(), time).toBe(text);
      expect(wrapper.find("#edit-date").attributes("aria-describedby"), time).toBe("edit-past-date");
    }
  });

  it("après l'enregistrement, le retour redit la date passée quand le serveur la dit passée, et seulement alors", async () => {
    const wrapper = await mountDetail({ scheduled_in_past: true });
    await wrapper.find("#edit-date").setValue("2026-10-20");
    await wrapper.find('[data-testid="visit-edit"]').trigger("submit");
    await flushPromises();
    expect(wrapper.text()).toContain(
      "Attention : elle est datée du mardi 20 octobre 2026, un jour déjà passé.",
    );

    document.body.innerHTML = "";
    const again = await mountDetail({ scheduled_in_past: false });
    await again.find("#edit-date").setValue("2026-10-20");
    await again.find('[data-testid="visit-edit"]').trigger("submit");
    await flushPromises();
    expect(again.text()).not.toContain("Attention : elle est datée");
  });
  // Geste relecture2 09:20Z : le refus du serveur partait seulement au prochain envoi.
  it("le refus du serveur part dès que la date ou l'heure change ; l'avertissement d'avance est recalculé", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: new Date("2026-11-23T10:00:00Z") });
    const wrapper = await mountDetail({}, true);
    const refusalShown = () =>
      wrapper.findAll(".flash--alert").filter((n) => n.text() === refusalText).length;
    const warning = () => wrapper.find('[data-testid="visit-past-date"]');
    const submit = async () => {
      await wrapper.find('[data-testid="visit-edit"]').trigger("submit");
      await flushPromises();
    };

    await wrapper.find("#edit-date").setValue("2026-10-20");
    await submit();
    expect(wrapper.text()).toContain(refusalText);
    expect(refusalShown(), "sous l'heure").toBe(1);

    await wrapper.find("#edit-time").setValue("11:00");
    expect(wrapper.text(), "après changement d'heure").not.toContain(refusalText);
    expect(warning().text(), "avertissement recalculé").toBe(
      "Cette date est déjà passée (mardi 20 octobre 2026) : une visite ne peut pas être déplacée dans le passé.",
    );

    await submit();
    expect(wrapper.text()).toContain(refusalText);
    await wrapper.find("#edit-date").setValue("2026-10-24");
    expect(wrapper.text(), "après changement de date").not.toContain(refusalText);
    expect(warning().exists(), "jour à venir : plus d'avertissement").toBe(false);
  });

  // Lot RELIQUAT R1 (relecture2 09/12 09:50Z : PATCH 429, écran « Une erreur est survenue. ») : la fiche dit d'attendre,
  // avec le délai du serveur en minutes ; sans délai donné, sans durée inventée.
  it("un refus par débit (429) dit « trop de tentatives » avec le délai du serveur, jamais « Une erreur est survenue. »", async () => {
    const i18n = createAppI18n("fr");
    const { t } = i18n.global as unknown as { t: (key: string, values?: Record<string, unknown>) => string };
    setThrottledMessage((minutes) =>
      minutes === undefined ? t("common.throttled") : t("common.throttled_minutes", { minutes }),
    );
    for (const [error, text] of [
      [
        new ApiError(429, { error: "too_many_requests", retry_after: 600 }),
        "Trop de tentatives : réessayez dans 10 min.",
      ],
      [
        new ApiError(429, { error: "too_many_requests", retry_after: 61 }),
        "Trop de tentatives : réessayez dans 2 min.",
      ],
      [new ApiError(429, null, 30), "Trop de tentatives : réessayez dans 1 min."],
      [new ApiError(429, null), "Trop de tentatives : réessayez un peu plus tard."],
    ] as const) {
      document.body.innerHTML = "";
      const wrapper = await mountDetail({}, error);
      await wrapper.find("#edit-purpose").setValue("Nom corrigé");
      await wrapper.find('[data-testid="visit-edit"]').trigger("submit");
      await flushPromises();
      expect(wrapper.text(), text).toContain(text);
      expect(wrapper.text(), text).not.toContain("Une erreur est survenue.");
      wrapper.unmount();
    }
  });
});
