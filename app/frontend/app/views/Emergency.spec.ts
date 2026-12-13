// Exigences couvertes : URG-07 (SMS d'évacuation), recette CDC du gel 9c03b31d (LOW) : une passerelle SMS devenue
// indisponible entre l'affichage et l'envoi (422 « unavailable ») affiche la consigne de repli, jamais l'erreur générique.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import Emergency from "./Emergency.vue";
import HoldButton from "@/app/components/HoldButton.vue";
import { createAppI18n } from "@/lib/i18n";
import { api, ApiError } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const emergency = {
  sites: [{ public_id: "s1", name: "Hall" }],
  site: { public_id: "s1", name: "Hall", time_zone: "Europe/Zurich", assembly_points: [] },
  evacuation: {
    public_id: "e1",
    drill: false,
    started_at: "2026-11-16T07:00:00Z",
    ended_at: null,
    triggered_by: "Chantal Rossi",
    tenant_name: "Acme SA",
    sms: {},
  },
  sms_available: true,
  last_ended: null,
  counts: { total: 1, safe: 0, missing: 1, left: 0 },
  server_time: "2026-11-16T07:01:00Z",
  rows: [],
};

describe("Emergency : SMS d'évacuation, passerelle devenue indisponible (URG-07)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("remplace le bouton par la consigne de repli sur un 422 « unavailable », sans erreur générique", async () => {
    setActivePinia(createPinia());
    vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
      if (init?.method === "POST" && path.endsWith("/sms")) throw new ApiError(422, { error: "unavailable" });
      return structuredClone(emergency);
    });
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: "/:p(.*)*", component: { template: "<div/>" } }],
    });
    const wrapper = mount(Emergency, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr"), router] },
    });
    await flushPromises();
    wrapper.findComponent(HoldButton).vm.$emit("confirm");
    await flushPromises();
    expect(wrapper.find("[data-testid='sms-unavailable']").text()).toContain(
      "Prévenez les présents de vive voix",
    );
    expect(wrapper.text()).not.toContain("Une erreur est survenue");
    expect(wrapper.findComponent(HoldButton).exists()).toBe(false);
    wrapper.unmount();
  });

  // Contrôle de la démo du 27/11 : la case de l'exercice promettait « un vrai SMS » alors que les SMS y sont simulés.
  it("ne promet jamais un vrai SMS pendant un exercice quand les SMS sont simulés (démonstration)", async () => {
    setActivePinia(createPinia());
    const drill = { ...structuredClone(emergency), sms_simulated: true };
    drill.evacuation.drill = true;
    vi.mocked(api).mockImplementation(async () => structuredClone(drill));
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: "/:p(.*)*", component: { template: "<div/>" } }],
    });
    const wrapper = mount(Emergency, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr"), router] },
    });
    await flushPromises();
    const label = wrapper.find("[data-testid='evacuation-sms'] label").text();
    expect(label).not.toContain("vrai SMS");
    expect(label).toContain("SIMULÉS");
    wrapper.unmount();
  });
});

// Exigences couvertes : URG-07 — refonte visuelle 27/11, points 9 et 18 : en démonstration, SMS remis par e-mail ; la phrase
// discrète le dit (jamais « aucun SMS ne part »), et après l'envoi l'aperçu du SMS envoyé (texte, destinataires, heure).
describe("Emergency : SMS de démonstration remis par e-mail (URG-07)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("avant l'envoi, dit « Démo : ce SMS est remis par e-mail. » (jamais « simulé »)", async () => {
    setActivePinia(createPinia());
    vi.mocked(api).mockImplementation(async () => ({ ...structuredClone(emergency), sms_demo_email: true }));
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: "/:p(.*)*", component: { template: "<div/>" } }],
    });
    const wrapper = mount(Emergency, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr"), router] },
    });
    await flushPromises();
    expect(wrapper.find("[data-testid='sms-demo-note']").text()).toBe("Démo : ce SMS est remis par e-mail.");
    expect(wrapper.find("[data-testid='sms-simulated']").exists()).toBe(false);
    expect(wrapper.find("[data-testid='sms-sent-preview']").exists()).toBe(false);
    wrapper.unmount();
  });

  it("après l'envoi, montre l'aperçu du SMS envoyé avec la phrase de démonstration", async () => {
    setActivePinia(createPinia());
    const sent = {
      ...structuredClone(emergency),
      sms_demo_email: true,
      sms_demo_preview: "ÉVACUATION en cours : Hall. Quittez le bâtiment.", // texte du serveur (site après un deux-points)
      evacuation: {
        ...emergency.evacuation,
        sms: { sent: 2 },
        sms_sent_at: "2026-11-16T07:02:00Z",
        sms_count: 2,
      },
    };
    vi.mocked(api).mockImplementation(async () => structuredClone(sent));
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: "/:p(.*)*", component: { template: "<div/>" } }],
    });
    const wrapper = mount(Emergency, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr"), router] },
    });
    await flushPromises();
    expect(wrapper.find("[data-testid='sms-simulated']").exists()).toBe(false);
    const preview = wrapper.find("[data-testid='sms-sent-preview']");
    expect(preview.find("[data-testid='sms-preview-note']").text()).toBe(
      "Démo : ce SMS est remis par e-mail.",
    );
    expect(preview.find("[data-testid='sms-bubble']").text()).toBe(sent.sms_demo_preview);
    expect(preview.text()).toContain("2 destinataires");
    expect(preview.text()).toContain("08:02");
    wrapper.unmount();
  });
});

// Refonte visuelle du 27/11 (relecture des captures finales) : en démonstration avec SMS remis par e-mail, la case de
// l'exercice ne promet jamais « un vrai SMS » (contradiction avec « Démo : ce SMS est remis par e-mail. »).
import { describe as describe2, expect as expect2, it as it2, vi as vi2 } from "vitest";
import { flushPromises as flush2, mount as mount2 } from "@vue/test-utils";
import EmergencyView from "./Emergency.vue";
import { createAppI18n as i18n2 } from "@/lib/i18n";
import { api as api2 } from "@/lib/api";

describe2("Urgence : case de l'exercice en démonstration (SMS remis par e-mail)", () => {
  it2("dit que le SMS est remis par e-mail, jamais « un vrai SMS »", async () => {
    vi2.mocked(api2).mockResolvedValue({
      sites: [{ public_id: "s1", name: "Siège" }],
      site: {
        public_id: "s1",
        name: "Siège",
        time_zone: "Europe/Zurich",
        assembly_points: [],
        entrances: [],
      },
      entrance: null,
      evacuation: {
        public_id: "e1",
        drill: true,
        started_at: "2026-11-27T23:00:00Z",
        started_by: "Sarah",
        sms_sent_at: null,
      },
      sms_available: true,
      sms_simulated: false,
      sms_demo_email: true,
      last_ended: null,
      counts: { on_site: 1, safe: 0, missing: 1 },
      server_time: "2026-11-27T23:00:10Z",
      rows: [],
    } as never);
    const wrapper = mount2(EmergencyView, {
      global: { plugins: [i18n2("fr")], stubs: { RouterLink: true } },
    });
    await flush2();
    const label = wrapper.find("label.check").text();
    expect2(label).not.toContain("vrai SMS");
    expect2(label).toContain("remis par e-mail");
    wrapper.unmount();
  });
});

// URG-07, §7.5 (tour du CDC du 28/11, lot B) : « SMS envoyé (destinataires : 1) ; SMS en cours d'envoi : 1 ; présents sans
// numéro utilisable : 0 » avec 9 présents en exercice. Le compte rendu de l'envoi couvre chaque présent (sans accord SMS,
// déjà prévenus) et ne dit jamais « en cours » à côté de « envoyé ».
describe("Emergency : compte rendu de l'envoi du SMS d'évacuation (URG-07)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("compte les présents sans accord SMS et ne contredit pas « envoyé »", async () => {
    setActivePinia(createPinia());
    const drill = { ...structuredClone(emergency), evacuation: { ...emergency.evacuation, drill: true } };
    let sent = false;
    vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
      if (init?.method === "POST" && path.endsWith("/sms")) {
        sent = true;
        return {
          queued: 1,
          without_phone: 0,
          without_consent: 8,
          already_sent: 0,
          evacuation: drill.evacuation,
        };
      }
      if (!sent) return structuredClone(drill);
      return {
        ...structuredClone(drill),
        evacuation: {
          ...drill.evacuation,
          sms: { sent: 1 },
          sms_sent_at: "2026-11-16T07:02:00Z",
          sms_count: 1,
        },
      };
    });
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: "/:p(.*)*", component: { template: "<div/>" } }],
    });
    const wrapper = mount(Emergency, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr"), router] },
    });
    await flushPromises();
    await wrapper.find("input[name='sms_drill']").setValue(true);
    wrapper.findComponent(HoldButton).vm.$emit("confirm");
    await flushPromises();
    expect(wrapper.find("[data-testid='sms-sent']").text()).toContain("destinataires : 1");
    const result = wrapper.find("[data-testid='sms-result']").text();
    expect(result).toContain("sans accord SMS : 8");
    expect(result).toContain("sans numéro utilisable : 0");
    expect(result).toContain("Destinataires de cet envoi : 1");
    expect(result).not.toContain("en cours");
    wrapper.unmount();
  });

  // Contrôle d'Axionyx du 28/11 (lot C, c2) : exercice, aucun présent avec accord SMS → 0 SMS ; l'écran dit « Aucun SMS
  // envoyé » et pourquoi, jamais « envoyé ».
  it("dit « Aucun SMS envoyé : aucun présent joignable avec accord SMS » quand personne n'est destinataire", async () => {
    setActivePinia(createPinia());
    const drill = { ...structuredClone(emergency), evacuation: { ...emergency.evacuation, drill: true } };
    vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
      if (init?.method === "POST" && path.endsWith("/sms"))
        return {
          queued: 0,
          without_phone: 0,
          without_consent: 6,
          already_sent: 0,
          reason: "no_consent",
          evacuation: drill.evacuation,
        };
      return structuredClone(drill);
    });
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: "/:p(.*)*", component: { template: "<div/>" } }],
    });
    const wrapper = mount(Emergency, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr"), router] },
    });
    await flushPromises();
    await wrapper.find("input[name='sms_drill']").setValue(true);
    wrapper.findComponent(HoldButton).vm.$emit("confirm");
    await flushPromises();
    const result = wrapper.find("[data-testid='sms-result']").text();
    expect(result).toMatch(/^Aucun SMS envoyé : aucun présent joignable avec accord SMS\./);
    expect(result).toContain("sans accord SMS : 6");
    expect(wrapper.find("[data-testid='sms-sent']").exists()).toBe(false);
    wrapper.unmount();
  });
});
