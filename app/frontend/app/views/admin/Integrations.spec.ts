// Exigences couvertes : INT-01, INT-02, INT-03, INT-04, INT-05, INT-06, INT-07, INT-10, INT-11, INT-12, OPT-03, VIS-15
// Refonte visuelle du 27/11, point 12 : l'écran Intégrations ne montre plus aucune clé technique (« fake »,
// « daily_passphrase », « smtp », « none », « browser »…), ni dans le tableau, ni dans « Mode dégradé » ; un adaptateur
// ou un mode inconnu a un libellé générique traduit. Le formulaire d'invitation simulée est mis en page (libellé
// au-dessus du champ), date et heure séparées, heure du SITE, et le message de retour s'affiche près du bouton.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Integrations from "./Integrations.vue";
import { createAppI18n, messages, SUPPORTED_LOCALES } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

type Labels = Record<string, Record<string, string> | string>;
const frAdapters = (messages.fr as { app: { integrations: { adapters: Labels } } }).app.integrations.adapters;
// Toutes les clés connues (la complétude face au registre Ruby est prouvée par integrations_display_spec.rb), plus un
// adaptateur et un mode inconnus.
const rows = Object.entries(frAdapters).flatMap(([domain, names]) =>
  typeof names === "string"
    ? []
    : Object.keys(names).map((adapter) => ({
        domain,
        adapter,
        label: adapter,
        simulated: false,
        mode: "real",
      })),
);
rows.push({
  domain: "printing",
  adapter: "zz_new_printer",
  label: "zz_new_printer",
  simulated: false,
  mode: "zz_mode",
});
const rawKeys = [...new Set(rows.map((r) => r.adapter).concat(["zz_mode", "messaging_fallback"]))];

function state(extra: object = {}) {
  return {
    integrations: rows,
    access_control: { last_real_issue_at: null, last_real_revoke_at: null, failing: 0, alerts: 0 },
    resilience: {
      rescue_accounts: 1,
      messaging_fallback: "smtp",
      directory_mirror_synced_at: null,
      smtp_auth: { state: "ok", last_refused_at: null },
    },
    demo: false,
    ...extra,
  };
}

async function render(locale: string, payload: object) {
  vi.mocked(api).mockResolvedValue(payload);
  const wrapper = mount(Integrations, {
    attachTo: document.body,
    global: { plugins: [createAppI18n(locale)] },
  });
  await flushPromises();
  return wrapper;
}

describe("Intégrations : aucune clé technique à l'écran", () => {
  afterEach(() => {
    vi.restoreAllMocks();
    document.body.innerHTML = "";
  });

  it("a au moins un adaptateur par domaine affiché", () => {
    expect(new Set(rows.map((r) => r.domain)).size).toBeGreaterThanOrEqual(11);
  });

  for (const locale of SUPPORTED_LOCALES) {
    it(`${locale} : chaque adaptateur et chaque mode ont un libellé humain, y compris le secours e-mail`, async () => {
      const wrapper = await render(locale, state());
      const cells = wrapper.findAll("tbody td").map((c) => c.text());
      expect(cells.length).toBe(rows.length * 3);
      const text = wrapper.text();
      expect(text).not.toMatch(/app\.integrations/);
      // Chaque cellule d'adaptateur EST le libellé traduit de sa clé (générique pour l'inconnu), jamais la clé.
      const t = (createAppI18n(locale) as unknown as { global: { t: (k: string) => string } }).global.t;
      rows.forEach((row, i) => {
        const expected =
          row.adapter === "zz_new_printer"
            ? t("app.integrations.adapters.unknown")
            : t(`app.integrations.adapters.${row.domain}.${row.adapter}`);
        expect(cells[i * 3 + 1], `${locale} ${row.domain}/${row.adapter}`).toBe(expected);
        expect(cells[i * 3 + 2]).toBe(
          row.mode === "zz_mode" ? t("app.integrations.modes.unknown") : t("app.integrations.modes.real"),
        );
      });
      for (const cell of cells) expect(rawKeys, `${locale} : « ${cell} »`).not.toContain(cell);
      expect(text).not.toMatch(/\b[a-z0-9]+_[a-z0-9_]+\b/); // aucune clé en snake_case
      expect(wrapper.get("[data-testid='messaging-fallback']").text()).not.toMatch(/«\s*smtp\s*»/);
      wrapper.unmount();
    });
  }

  it("dit la messagerie de la démonstration et l'invitation Outlook simulée, jamais « réel »", async () => {
    const wrapper = await render(
      "fr",
      state({
        demo: true,
        demo_invitation_zone: "Europe/Zurich",
        integrations: [
          { domain: "messaging", adapter: "demo_inbox", label: "smtp", simulated: true, mode: "demo_inbox" },
          { domain: "mailbox", adapter: "demo_form", label: "none", simulated: true, mode: "demo_form" },
        ],
      }),
    );
    const messaging = wrapper.get("[data-domain='messaging']").text();
    expect(messaging).toContain("boîte de réception de la démonstration");
    expect(messaging).not.toContain("réel");
    expect(wrapper.get("[data-domain='mailbox']").text()).toContain("ci-dessous");
  });
});

describe("Intégrations : invitation Outlook simulée mise en page", () => {
  afterEach(() => {
    vi.restoreAllMocks();
    document.body.innerHTML = "";
  });

  it("met chaque champ dans un bloc .field (libellé puis champ), date et heure du site séparées, retour près du bouton", async () => {
    const wrapper = await render("fr", state({ demo: true, demo_invitation_zone: "Europe/Zurich" }));
    const form = wrapper.get("[data-testid='demo-invitation'] form");
    const inputs = form.findAll("input");
    expect(inputs.length).toBe(6);
    for (const input of inputs) {
      const field = input.element.closest(".field");
      expect(field, input.attributes("id")).not.toBeNull();
      const label = field!.querySelector(`label[for='${input.attributes("id")}']`);
      expect(label, input.attributes("id")).not.toBeNull();
      expect(label!.compareDocumentPosition(input.element) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    }
    expect(form.find("input[type='datetime-local']").exists()).toBe(false);
    expect(form.get("#demo-inv-date").attributes("type")).toBe("date");
    expect(form.get("#demo-inv-time").attributes("type")).toBe("time");
    expect(form.get("label[for='demo-inv-time']").text()).toContain("Europe/Zurich");

    let posted: { invitation: Record<string, unknown> } | null = null;
    vi.mocked(api).mockImplementation(async (_path: string, init?: RequestInit) => {
      posted = JSON.parse(String(init?.body));
      return { invitation: { subject: "Revue", authenticated: false } };
    });
    await form.get("#demo-inv-subject").setValue("Revue");
    await form.get("#demo-inv-date").setValue("2026-12-03");
    await form.get("#demo-inv-time").setValue("14:30");
    // Relecture dans la langue de l'interface, quel que soit l'affichage du champ natif (langue du navigateur).
    expect(form.get("[data-testid='demo-invitation-when']").text()).toContain("jeudi 3 décembre 2026");
    expect(form.get("[data-testid='demo-invitation-when']").text()).toContain("14:30");
    await form.get("#demo-inv-name").setValue("Marie Curie");
    await form.get("#demo-inv-email").setValue("marie@radium.example");
    await form.trigger("submit");
    await flushPromises();
    expect(posted!.invitation.starts_at).toBe("2026-12-03T14:30");
    // Le retour est dans la rangée du bouton, à l'endroit du clic.
    const actions = form.get(".actions-row");
    expect(actions.find("button[type='submit']").exists()).toBe(true);
    expect(actions.get("[data-testid='demo-invitation-sent']").text()).toContain("Visites");
  });
});

// INT-02, REC-06, §7.5 (tour du CDC du 28/11, lot B) : après « Rétabli : badges remis en émission maintenant : 1 »,
// l'écran gardait « Badges en file de reprise : 1 » et « dernier badge émis : aucun » (capture sc-23). Après le
// rétablissement, l'écran dit que l'émission est en cours puis relit l'état jusqu'à ce que la file soit vide ; la
// dernière émission simulée s'affiche comme telle.
describe("Intégrations : rétablissement de la panne simulée du contrôle d'accès", () => {
  afterEach(() => {
    vi.useRealTimers();
    document.body.innerHTML = "";
  });

  it("dit « en cours de reprise », relit l'état puis montre la file vide et le badge émis (simulation)", async () => {
    vi.useFakeTimers();
    const demo = {
      demo: true,
      demo_outages: { access_control: true, messaging: false },
      demo_queued_emails: 0,
    };
    const before = state({
      ...demo,
      access_control: { last_real_issue_at: null, last_real_revoke_at: null, failing: 1, alerts: 0 },
    });
    const restored = { ...demo, demo_outages: { access_control: false, messaging: false } };
    const pending = state({
      ...restored,
      access_control: { last_real_issue_at: null, last_real_revoke_at: null, failing: 1, alerts: 0 },
    });
    const done = state({
      ...restored,
      access_control: {
        last_real_issue_at: null,
        last_real_revoke_at: null,
        last_simulated_issue_at: "2026-11-28T09:15:00Z",
        last_simulated_revoke_at: null,
        failing: 0,
        alerts: 0,
      },
    });
    const gets = [before, pending, done];
    vi.mocked(api).mockImplementation(async (_path: string, init?: RequestInit) => {
      if (init?.method === "PATCH") return { demo_outages: restored.demo_outages, resumed: 1 };
      return structuredClone(gets.length > 1 ? gets.shift() : gets[0]);
    });
    const wrapper = mount(Integrations, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    expect(wrapper.find("[data-testid='badges-queued']").text()).toBe("Badges en file de reprise : 1");
    await wrapper.find("[data-action='restore-access_control']").trigger("click");
    await flushPromises();
    expect(wrapper.find("[data-testid='badges-queued']").text()).toBe("Badges en cours d'émission : 1");
    expect(wrapper.find("[data-testid='demo-outage-notice']").text()).not.toContain("maintenant : 1");
    await vi.advanceTimersByTimeAsync(2500);
    await flushPromises();
    expect(wrapper.find("[data-testid='badges-queued']").text()).toBe("Badges en file de reprise : 0");
    expect(wrapper.find("[data-testid='demo-outage-notice']").text()).toContain("badge émis");
    const activity = wrapper.find("[data-testid='access-control-activity']").text();
    expect(activity).toContain("simulation");
    expect(activity).not.toContain("dernier badge émis : aucun");
    wrapper.unmount();
  });
});

// Contrôle du 28/11 (décisions d'Axionyx 20h4x) : la panne simulée de la MESSAGERIE parlait de
// badges (« les badges passent dans la file de reprise », « badges remis en émission : 0 ») ; le nombre de comptes de
// secours s'affichait comme une pastille au lieu d'une ligne de texte.
describe("Intégrations : panne simulée de la messagerie et comptes de secours", () => {
  afterEach(() => {
    vi.restoreAllMocks();
    document.body.innerHTML = "";
  });

  it.each(["fr", "de", "en"])(
    "%s : panne et reprise de la messagerie dites avec les e-mails, jamais les badges",
    async (locale) => {
      const demo = {
        demo: true,
        demo_outages: { access_control: false, messaging: false },
        demo_queued_emails: 2,
      };
      vi.mocked(api).mockImplementation(async (_path: string, init?: RequestInit) => {
        if (init?.method === "PATCH") return { demo_outages: demo.demo_outages, resumed: 2 };
        return structuredClone(state(demo));
      });
      const wrapper = mount(Integrations, {
        attachTo: document.body,
        global: { plugins: [createAppI18n(locale)] },
      });
      await flushPromises();
      const badge = /badge/i;
      await wrapper.find("[data-action='outage-messaging']").trigger("click");
      await flushPromises();
      const started = wrapper.get("[data-testid='demo-outage-notice']").text();
      expect(started).not.toMatch(badge);
      expect(started).toMatch(/e-mail/i);
      await wrapper.find("[data-action='outage-messaging']").trigger("click");
      await flushPromises();
    },
  );

  it("reprise de la messagerie : e-mails remis en envoi, jamais « badges remis en émission »", async () => {
    const demo = {
      demo: true,
      demo_outages: { access_control: false, messaging: true },
      demo_queued_emails: 2,
    };
    vi.mocked(api).mockImplementation(async (_path: string, init?: RequestInit) => {
      if (init?.method === "PATCH")
        return { demo_outages: { access_control: false, messaging: false }, resumed: 2 };
      return structuredClone(state(demo));
    });
    const wrapper = mount(Integrations, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await flushPromises();
    await wrapper.find("[data-action='restore-messaging']").trigger("click");
    await flushPromises();
    const text = wrapper.get("[data-testid='demo-outage-notice']").text();
    expect(text).not.toMatch(/badge/i);
    expect(text).toContain("e-mails retenus (2) partent dans les 30 secondes");
  });

  it("le nombre de comptes de secours est une ligne de texte, pas une pastille", async () => {
    const wrapper = await render("fr", state());
    const item = wrapper.get("[data-testid='rescue-accounts']");
    expect(item.find(".tag").exists()).toBe(false);
    expect(item.text()).toBe("Comptes de secours avec TOTP pouvant lancer l'évacuation : 1");
  });
});
