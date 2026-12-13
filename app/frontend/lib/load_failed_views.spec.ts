// Exigences couvertes : DISP-02, §7.5 (décision d'Axionyx du 28/11, lot C). Une lecture qui échoue ne laisse JAMAIS une
// liste vide muette ni un écran blanc : chaque écran et chaque liste chargés par api() dans le back-office et le kiosque
// est monté ici avec une réponse PERDUE
// (NetworkError) ; il doit dire « Réponse non reçue » (role="alert") et proposer « Réessayer », qui relance la lecture.
// Le lien visiteur (/visit) ne lit rien par GET (contexte posé dans la page) : rien à monter.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount, type VueWrapper } from "@vue/test-utils";
import { createPinia, setActivePinia, type Pinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import { activeRoutePlugin } from "@/test/router";
import type { Component } from "vue";
import { createAppI18n } from "@/lib/i18n";
import { api, ApiError, NetworkError } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import type { AppContext } from "@/app/types";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));
vi.mock("@/lib/cable", () => ({ live: () => ({ stop: () => undefined }) }));

import Home from "@/app/views/Home.vue";
import Visits from "@/app/views/Visits.vue";
import Visitors from "@/app/views/Visitors.vue";
import Registry from "@/app/views/Registry.vue";
import Presence from "@/app/views/Presence.vue";
import Emergency from "@/app/views/Emergency.vue";
import RollCall from "@/app/views/RollCall.vue";
import Statistics from "@/app/views/Statistics.vue";
import VisitDetail from "@/app/views/VisitDetail.vue";
import VisitNew from "@/app/views/VisitNew.vue";
import Approvals from "@/app/views/Approvals.vue";
import AuditLog from "@/app/views/AuditLog.vue";
import Watchlist from "@/app/views/Watchlist.vue";
import Preferences from "@/app/views/Preferences.vue";
import Parcels from "@/app/views/Parcels.vue";
import Kiosks from "@/app/views/Kiosks.vue";
import ApiTokens from "@/app/views/admin/ApiTokens.vue";
import DataSubjects from "@/app/views/admin/DataSubjects.vue";
import Directory from "@/app/views/admin/Directory.vue";
import EmailTemplates from "@/app/views/admin/EmailTemplates.vue";
import Integrations from "@/app/views/admin/Integrations.vue";
import Notifications from "@/app/views/admin/Notifications.vue";
import Policies from "@/app/views/admin/Policies.vue";
import PolicyEdit from "@/app/views/admin/PolicyEdit.vue";
import RetentionRules from "@/app/views/admin/RetentionRules.vue";
import Roles from "@/app/views/admin/Roles.vue";
import SiteEdit from "@/app/views/admin/SiteEdit.vue";
import Sites from "@/app/views/admin/Sites.vue";
import TenantSettings from "@/app/views/admin/TenantSettings.vue";
import VisitorTypeEdit from "@/app/views/admin/VisitorTypeEdit.vue";
import VisitorTypes from "@/app/views/admin/VisitorTypes.vue";
import Webhooks from "@/app/views/admin/Webhooks.vue";
import DeskWalkIn from "@/app/components/DeskWalkIn.vue";
import EmployeePresencePanel from "@/app/components/EmployeePresencePanel.vue";
import HostPicker from "@/app/components/HostPicker.vue";
import InvitationsPanel from "@/app/components/InvitationsPanel.vue";
import ScheduledExports from "@/app/components/ScheduledExports.vue";
import SiteSettingsCopy from "@/app/components/SiteSettingsCopy.vue";
import SsoSettings from "@/app/components/SsoSettings.vue";
import VisitHostPicker from "@/app/components/VisitHostPicker.vue";
import WatchlistAlerts from "@/app/components/WatchlistAlerts.vue";
import HostSearch from "@/kiosk/views/HostSearch.vue";
import Expected from "@/kiosk/views/Expected.vue";
import Departure from "@/kiosk/views/Departure.vue";
import Returning from "@/kiosk/views/Returning.vue";
import Summary from "@/kiosk/views/Summary.vue";

type Wrapper = VueWrapper<unknown>;
interface Case {
  name: string;
  component: Component;
  props?: Record<string, unknown>;
  path?: string; // adresse du routeur (paramètres lus par useRoute)
  permissions?: string[]; // par défaut : toutes
  kiosk?: boolean;
  // Réponses servies avant l'échec visé (les autres lectures restent perdues).
  serve?: Record<string, unknown>;
  scope?: string; // l'alerte et « Réessayer » attendus DANS ce bloc
  // Lecture déclenchée par l'utilisateur (recherche, bouton) plutôt qu'au montage.
  act?: (wrapper: Wrapper) => Promise<void>;
}

async function type(wrapper: Wrapper, selector: string, value: string) {
  const input = wrapper.find(selector);
  await input.setValue(value);
  await input.trigger("input");
  await vi.advanceTimersByTimeAsync(400);
}

const CASES: Case[] = [
  { name: "Accueil (réception)", component: Home },
  { name: "Accueil (hôte)", component: Home, permissions: ["visits.read_own", "presence.read_own"] },
  { name: "Mes visites", component: Visits },
  { name: "Carnet d'adresses", component: Visitors },
  { name: "Registre", component: Registry },
  { name: "Sur site", component: Presence },
  { name: "Urgence", component: Emergency },
  {
    name: "Urgence : bilan de la dernière évacuation",
    component: Emergency,
    serve: {
      "/app/emergency": {
        sites: [{ public_id: "s1", name: "Hall" }],
        site: { public_id: "s1", name: "Hall", time_zone: "Europe/Zurich", assembly_points: [] },
        evacuation: null,
        last_ended: { public_id: "e0", ended_at: "2026-11-27T09:00:00Z" },
        counts: { total: 0, safe: 0, missing: 0, left: 0 },
        server_time: "2026-11-28T09:00:00Z",
        rows: [],
      },
    },
    scope: '[data-testid="evacuation-report"]',
    act: async (w) => {
      await w
        .findAll("button")
        .find((b) => b.text() === "Voir le rapport")!
        .trigger("click");
    },
  },
  { name: "Appel nominal", component: RollCall, props: { id: "e1" } },
  { name: "Statistiques", component: Statistics },
  { name: "Fiche de visite", component: VisitDetail, path: "/visits/v1" },
  { name: "Nouvelle visite", component: VisitNew },
  { name: "Approbations", component: Approvals },
  { name: "Journal", component: AuditLog },
  { name: "Liste de surveillance", component: Watchlist },
  { name: "Préférences", component: Preferences },
  {
    name: "Préférences : recherche d'un collègue",
    component: Preferences,
    serve: {
      "/app/preferences": {
        preferences: { email: true, teams: false, teams_available: false, delegate: null, delegators: [] },
      },
      "/app/employee_presence": { sites: [] },
    },
    scope: '[data-testid="delegate"]',
    act: (w) => type(w, "#delegate-query", "Fav"),
  },
  { name: "Colis", component: Parcels },
  {
    name: "Colis : recherche du destinataire",
    component: Parcels,
    serve: {
      "/app/parcels": {
        sites: [{ public_id: "s1", name: "Hall" }],
        site: { public_id: "s1", name: "Hall", time_zone: "Europe/Zurich" },
        awaiting: [],
        closed: [],
      },
    },
    scope: '[data-testid="parcel-new"]',
    act: (w) => type(w, "#parcel-recipient-search", "Fav"),
  },
  { name: "Bornes", component: Kiosks },
  { name: "Jetons d'API", component: ApiTokens },
  {
    name: "Personnes concernées (recherche)",
    component: DataSubjects,
    act: async (w) => {
      await w.find("input[name=q]").setValue("Curie");
      await w.find("form").trigger("submit");
    },
  },
  { name: "Annuaire", component: Directory },
  { name: "Gabarits d'e-mail", component: EmailTemplates },
  { name: "Intégrations", component: Integrations },
  { name: "Envois", component: Notifications },
  { name: "Règlements", component: Policies },
  { name: "Règlement (fiche)", component: PolicyEdit, props: { id: "p1" } },
  { name: "Conservation", component: RetentionRules },
  { name: "Rôles", component: Roles },
  { name: "Site (fiche)", component: SiteEdit, props: { id: "s1" } },
  { name: "Sites", component: Sites },
  { name: "Réglages de l'entité", component: TenantSettings },
  { name: "Type de visiteur (fiche)", component: VisitorTypeEdit, props: { id: "vt1" } },
  { name: "Types de visiteur", component: VisitorTypes },
  { name: "Webhooks", component: Webhooks },
  { name: "Accueil sans rendez-vous (poste)", component: DeskWalkIn, props: { site: "s1", errors: {} } },
  { name: "Présence des collaborateurs", component: EmployeePresencePanel },
  {
    name: "Choix d'hôtes (administration)",
    component: HostPicker,
    props: { modelValue: [] },
    act: (w) => type(w, "#host-search", "Rou"),
  },
  { name: "Invitations Outlook", component: InvitationsPanel },
  { name: "Exports programmés", component: ScheduledExports, props: { sites: [] } },
  { name: "Copie des réglages d'un site", component: SiteSettingsCopy, props: { siteId: "s1" } },
  { name: "Connexion unique", component: SsoSettings },
  {
    name: "Choix de l'hôte (visite, poste)",
    component: VisitHostPicker,
    props: { inputId: "host" },
    act: (w) => type(w, "#host", "Rou"),
  },
  { name: "Alertes de surveillance", component: WatchlistAlerts },
  {
    name: "Kiosque : recherche de l'hôte",
    component: HostSearch,
    kiosk: true,
    act: (w) => type(w, "#host-query", "Rou"),
  },
  { name: "Kiosque : Wi-Fi à l'écran", component: Summary, kiosk: true },
];

function bootKiosk() {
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
        theme: { colors: {}, texts: {}, assets: {} },
      },
    ],
    locale: "fr",
  } as never);
  store.chooseTenant("acme");
  store.result = {
    check_in: { public_id: "c1" },
    host: { name: "David Favre", notified: true },
    waiting_area: null,
    instructions: null,
    departure_qr: "data:image/svg+xml;base64,PHN2Zy8+",
    preview: false,
    wifi: { mode: "screen", url: "/kiosk/wifi/c1" },
  } as never;
}

async function mountCase(c: Case, pinia: Pinia, locale = "fr") {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/visits/:id", component: { template: "<div />" } },
      { path: "/:pathMatch(.*)*", component: { template: "<div />" } },
    ],
  });
  await router.push(c.path ?? "/");
  await router.isReady();
  const session = useSessionStore();
  session.boot({
    user: { name: "Hugo Perrin", login: "h.perrin" },
    tenant: { public_id: "t1", name: "Acme SA" },
    permissions: c.permissions ?? [],
    time_zone: "Europe/Zurich",
  } as unknown as AppContext);
  if (!c.permissions) session.can = () => true;
  if (c.kiosk) bootKiosk();
  return mount(c.component, {
    props: c.props,
    attachTo: document.body,
    global: {
      plugins: [pinia, router, activeRoutePlugin(router), createAppI18n(locale)],
      stubs: { FirstSteps: true, Kiosks: c.component === Home ? true : false },
    },
  }) as Wrapper;
}

describe("Lecture qui échoue : jamais une liste vide muette (DISP-02, lot C du 28/11)", () => {
  let pinia: Pinia;
  beforeEach(() => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    pinia = createPinia();
    setActivePinia(pinia);
    vi.mocked(api).mockReset();
    vi.mocked(api).mockRejectedValue(new NetworkError("Failed to fetch"));
    vi.spyOn(window, "confirm").mockReturnValue(true);
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
    document.body.innerHTML = "";
  });

  it.each(CASES)("$name : « Réponse non reçue » et « Réessayer » qui relance la lecture", async (c) => {
    if (c.serve) {
      const served = c.serve;
      vi.mocked(api).mockImplementation(async (path: string) => {
        const hit = served[path];
        if (hit) return structuredClone(hit) as never;
        throw new NetworkError("Failed to fetch");
      });
    }
    const wrapper = await mountCase(c, pinia);
    await flushPromises();
    if (c.act) await c.act(wrapper);
    await flushPromises();
    const root = c.scope ? wrapper.find(c.scope) : wrapper;
    expect(root.exists(), `${c.name} : bloc ${c.scope} absent`).toBe(true);
    const alerts = root.findAll('[role="alert"]').filter((a) => a.text().includes("Réponse non reçue"));
    expect(alerts.length, `${c.name} : aucune alerte « Réponse non reçue »`).toBeGreaterThan(0);
    const retry = root.findAll("button").find((b) => b.text() === "Réessayer");
    expect(retry, `${c.name} : aucun bouton « Réessayer »`).toBeTruthy();
    const before = vi.mocked(api).mock.calls.length;
    await retry!.trigger("click");
    await vi.advanceTimersByTimeAsync(400);
    await flushPromises();
    expect(vi.mocked(api).mock.calls.length, `${c.name} : « Réessayer » ne relance rien`).toBeGreaterThan(
      before,
    );
    wrapper.unmount();
  });
});

// (ordre d'Axionyx du 28/11, lot C ; KIO-01, KIO-15) : un refus du serveur au kiosque (403, 404) affichait
// le texte du back-office (« Vous n'avez pas les droits pour cette action. », « … avec votre compte ») à un visiteur qui n'a
// ni droits ni compte. Le kiosque a ses propres textes, en FR, DE et EN ; aucun texte `app.*` n'y est rendu.
const BACK_OFFICE_TEXTS = {
  fr: ["Vous n'avez pas les droits", "avec votre compte", "Fiche introuvable"],
  de: ["keine Berechtigung", "mit Ihrem Konto", "Eintrag nicht gefunden"],
  en: ["not allowed", "your account", "this record"],
};
const KIOSK_REFUSALS = {
  fr: {
    403: "Cette tablette ne peut pas faire cela. Adressez-vous à l'accueil.",
    404: "Introuvable sur cette tablette. Adressez-vous à l'accueil.",
    expected_only: "Sans rendez-vous ? Adressez-vous à l'accueil.",
  },
  de: {
    403: "Dieses Tablet kann das nicht. Bitte wenden Sie sich an den Empfang.",
    404: "Auf diesem Tablet nicht gefunden. Bitte wenden Sie sich an den Empfang.",
    expected_only: "Ohne Termin? Bitte wenden Sie sich an den Empfang.",
  },
  en: {
    403: "This tablet cannot do that. Please go to the reception desk.",
    404: "Not found on this tablet. Please go to the reception desk.",
    expected_only: "No appointment? Please go to the reception desk.",
  },
} as const;

describe("Kiosque : un refus du serveur dit un texte de borne, jamais celui du back-office", () => {
  let pinia: Pinia;
  beforeEach(() => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    pinia = createPinia();
    setActivePinia(pinia);
    vi.mocked(api).mockReset();
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
    document.body.innerHTML = "";
  });

  const kioskCases = CASES.filter((c) => c.kiosk);
  for (const locale of ["fr", "de", "en"] as const)
    for (const [status, payload, expected] of [
      [403, { error: "forbidden" }, KIOSK_REFUSALS[locale][403]],
      [403, { error: "expected_only" }, KIOSK_REFUSALS[locale].expected_only],
      [404, { error: "not_found" }, KIOSK_REFUSALS[locale][404]],
    ] as const)
      it.each(kioskCases)(`$name (${locale}) : ${status} ${payload.error} → texte de la borne`, async (c) => {
        vi.mocked(api).mockRejectedValue(new ApiError(status, payload));
        const wrapper = await mountCase(c, pinia, locale);
        await flushPromises();
        if (c.act) await c.act(wrapper);
        await vi.advanceTimersByTimeAsync(400);
        await flushPromises();
        const alert = wrapper.find('[data-testid="load-failed"]');
        expect(alert.exists(), `${c.name} : aucune alerte`).toBe(true);
        expect(alert.text()).toBe(expected);
        for (const text of BACK_OFFICE_TEXTS[locale]) expect(wrapper.text()).not.toContain(text);
        wrapper.unmount();
      });
});

// Recensement : aucun écran du kiosque ne rend un texte `app.*` ; toute alerte de lecture y porte
// space="kiosk" (texte de borne pour un refus du serveur).
describe("Kiosque : aucun texte du back-office dans le code de la borne", () => {
  const root = resolve(__dirname, "../kiosk");
  const files = (dir: string): string[] =>
    readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
      e.isDirectory()
        ? files(join(dir, e.name))
        : /\.(vue|ts)$/.test(e.name) && !/\.spec\.ts$/.test(e.name)
          ? [join(dir, e.name)]
          : [],
    );
  it.each(files(root).map((f) => [f.slice(root.length + 1), f]))("%s", (_name, file) => {
    const source = readFileSync(file, "utf8");
    expect(source).not.toMatch(/["'`]app\.[a-z_]+/);
    for (const tag of source.match(/<LoadFailed\b[^>]*>/gs) ?? []) expect(tag).toContain('space="kiosk"');
  });
});

// V2-3 : plus de liste de visiteurs cherchée par nom au kiosque ; l'adresse e-mail se valide par un bouton.
// Une validation sans réponse dit « Adressez-vous à l'accueil » ; une adresse inconnue, le message neutre de l'écran ;
// jamais un texte du back-office, jamais une requête avant « Valider ».
describe("Kiosque : identification par e-mail sans réponse ou inconnue (V2-3)", () => {
  let pinia: Pinia;
  beforeEach(() => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    pinia = createPinia();
    setActivePinia(pinia);
    vi.mocked(api).mockReset();
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
    document.body.innerHTML = "";
  });

  const screens = [
    {
      name: "rendez-vous",
      component: Expected,
      input: "#appointment-email",
      unknown: "Aucun rendez-vous aujourd'hui",
    },
    {
      name: "départ",
      component: Departure,
      input: "#departure-email",
      unknown: "Aucune arrivée enregistrée aujourd'hui",
    },
    { name: "déjà venu·e", component: Returning, input: "#returning-email", unknown: "Adresse non trouvée" },
  ];
  for (const [label, error, expected] of [
    ["réseau coupé", new NetworkError("Failed to fetch"), "Adressez-vous à l'accueil."],
    ["adresse inconnue", new ApiError(404, { error: "not_found" }), null],
  ] as const)
    it.each(screens)(`$name : ${label} → texte de la borne`, async (screen) => {
      vi.mocked(api).mockRejectedValue(error);
      const wrapper = await mountCase({ name: screen.name, component: screen.component, kiosk: true }, pinia);
      await flushPromises();
      await type(wrapper, screen.input, "camille.exempla@exemple.ch");
      expect(vi.mocked(api)).not.toHaveBeenCalled();
      await wrapper.find('[data-testid="email-form"]').trigger("submit");
      await flushPromises();
      expect(vi.mocked(api)).toHaveBeenCalledTimes(1);
      const alert = wrapper.find('[role="alert"]');
      expect(alert.text()).toContain(expected ?? screen.unknown);
      for (const text of BACK_OFFICE_TEXTS.fr) expect(wrapper.text()).not.toContain(text);
      wrapper.unmount();
    });
});
