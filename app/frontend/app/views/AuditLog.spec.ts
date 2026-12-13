// Exigences couvertes : ADM-10, SECU-06 (refonte visuelle 27/11, point 21, constat du robot de parcours « zéro plantage »)
// : le détail d'un évènement montrait des valeurs brutes (« enabled : true », « source : ldap »). Les valeurs oui/non et
// les protocoles connus sont écrits en clair, dans la langue de l'écran.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import AuditLog from "./AuditLog.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const event = {
  occurred_at: "2026-11-27T20:00:00Z",
  actor: "demo.admin",
  action: "sso.configured",
  subject_type: null,
  before: { protocol: "oidc", enabled: true },
  after: { protocol: "saml", enabled: false, source: "ldap", template: "visitor_mailer.invitation" },
};

describe("Journal : valeurs en clair (ADM-10)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  for (const [locale, yes, no] of [
    ["fr", "oui", "non"],
    ["de", "ja", "nein"],
    ["en", "yes", "no"],
  ]) {
    it(`écrit oui/non et les protocoles en clair (${locale})`, async () => {
      vi.mocked(api).mockResolvedValue({
        per_page: 50,
        events: [event],
        actions: ["sso.configured"],
        more: false,
        exportable: false,
      } as never);
      const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
      await flushPromises();
      const text = wrapper.get("tbody").text();
      expect(text).not.toMatch(/\b(true|false|ldap|oidc|saml)\b/);
      expect(text).toContain(`: ${yes}`);
      expect(text).toContain(`: ${no}`);
      expect(text).toContain("OpenID Connect");
      expect(text).toContain("SAML 2.0");
      expect(text).toContain("LDAP");
      expect(text).not.toContain("visitor_mailer"); // modèle d'e-mail nommé par son libellé
    });
  }
});

// Refonte visuelle du 27/11 (point 21, reste du robot) : les NOMS des champs du détail étaient bruts (« evacuation_report »,
// « data_type », « visitor_type ») ; chaque champ a un libellé dans la langue de l'écran, un champ inconnu est au moins
// écrit en mots (jamais en snake_case).
describe("Journal : noms des champs en clair (ADM-10)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each([
    ["fr", ["Rapport d'évacuation", "Type de données", "Simulé", "Type de visiteur", "Champ futur exemple"]],
    ["de", ["Evakuierungsbericht", "Datenart", "Simuliert", "Besuchertyp", "Champ futur exemple"]],
    ["en", ["Evacuation report", "Data type", "Simulated", "Visitor type", "Champ futur exemple"]],
  ])("libellés des champs (%s)", async (locale, labels) => {
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events: [
        {
          ...event,
          before: null,
          after: {
            evacuation_report: true,
            data_type: "visits",
            simulated: true,
            visitor_type: "Visiteur",
            champ_futur_exemple: 1,
          },
        },
      ],
      actions: ["sso.configured"],
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
    await flushPromises();
    const text = wrapper.get("tbody").text();
    // Séparateur de la langue : « Libellé : » en français, « Label: » en allemand et en anglais (contrôle du 28/11).
    const sep = locale === "fr" ? " :" : ":";
    for (const label of labels) expect(text).toContain(`${label}${sep}`);
    expect(text).not.toMatch(/\b[a-z]+_[a-z_]+ ?:/);
  });
});

// Relecture d'Axionyx du 28/11 sur la démo (le PDF montre le Journal comme atout : « qui, quand, avant/après ») : un
// changement s'écrivait « Nom : from:Votre entreprise,to:Exemple Présenté SA » et « Champs modifiés : name », une lecture entre entités
// « Entités : 1,2 · Portée : emergency ». Avant → après en clair, champs nommés, portée traduite, nombre d'entités.
describe("Journal : avant → après et valeurs composées en clair (ADM-10)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("écrit « Ancien SA → Nouveau SA », les champs modifiés par leur nom, la portée et le nombre d'entités", async () => {
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events: [
        {
          occurred_at: "2026-11-28T02:03:31Z",
          actor: "demo.admin",
          action: "tenant.updated",
          subject_type: null,
          before: null,
          after: { fields: ["name"], name: { from: "Ancien SA", to: "Nouveau SA" } },
        },
        {
          occurred_at: "2026-11-28T02:04:00Z",
          actor: "demo.admin",
          action: "cross_tenant.read",
          subject_type: null,
          before: null,
          after: { tenants: [1, 2], scope: "emergency" },
        },
      ],
      actions: ["tenant.updated", "cross_tenant.read"],
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    const text = wrapper.get("tbody").text();
    expect(text).toContain("Nom : Ancien SA → Nouveau SA");
    // Tour du CDC du 28/11 (lot B, B4) : « Champs modifiés : Nom · Nom : … » était une redite ; le champ déjà détaillé
    // n'est plus répété dans « Champs modifiés ».
    expect(text).not.toContain("Champs modifiés : Nom");
    expect(text).toContain("Entités : 2");
    expect(text).toContain("Portée : urgence");
    expect(text).not.toMatch(/from:|to:|emergency|\b1,2\b|: name\b/);
  });

  // (lot C) : une lecture inter-entités regroupée dit sa fenêtre, son jour et sa période ; le
  // repère de session reste technique (jamais affiché).
  it("écrit la fenêtre de regroupement d'une lecture inter-entités, sans la session", async () => {
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events: [
        {
          occurred_at: "2026-11-28T02:04:00Z",
          actor: "demo.admin",
          action: "cross_tenant.read",
          subject_type: null,
          before: null,
          after: {
            tenants: [1, 2],
            scope: "statistics",
            period: { from: "2026-11-21", to: "2026-11-28" },
            session: 4711,
            window_min: 15,
          },
        },
      ],
      actions: ["cross_tenant.read"],
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    const text = wrapper.get("tbody").text();
    expect(text).toContain("Relectures regroupées (minutes) : 15");
    expect(text).toContain("Période : 21 nov. 2026 → 28 nov. 2026"); // dates au format de la langue (contrôle du 28/11)
    expect(text).not.toMatch(/4711|Session|Window/);
  });
});

describe("Journal : motifs, genres et borne en clair (ADM-10)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("écrit le motif d'un refus, le genre d'une recherche et « Borne » au lieu d'un identifiant", async () => {
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events: [
        {
          occurred_at: "2026-11-28T02:00:00Z",
          actor: "demo.admin",
          action: "session.login_failed",
          subject_type: null,
          before: null,
          after: { reason: "invalid_otp" },
        },
        {
          occurred_at: "2026-11-28T02:01:00Z",
          actor: "kiosk:01a21e9a-5e51-7b3f-af33-43c7b181c85a",
          action: "kiosk.search",
          subject_type: null,
          before: null,
          after: { kind: "expected", results: 0 },
        },
      ],
      actions: ["session.login_failed", "kiosk.search"],
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    const text = wrapper.get("tbody").text();
    expect(text).toContain("Motif : code de double authentification incorrect");
    expect(text).toContain("Genre : visiteur attendu");
    expect(text).toContain("Borne");
    expect(text).not.toMatch(/invalid_otp|expected|kiosk:|01a21e9a/);
  });
});

// ADM-10, SECU-06, §7.5 (tour du CDC du 28/11, lot B) : restes bruts du journal sur la démo : « Site : <identifiant
// interne> », « Usage : cancel/sms/sign », « Visitors », « For self », « Révoqué : 0 », « après : » vide, « Nom · Nom ».
describe("Journal : plus aucun identifiant interne ni reste brut (ADM-10, SECU-06)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });
  const site = "01a2a0c4-1111-7aaa-8bbb-0123456789ab";
  const other = "01a2a0c4-2222-7ccc-8ddd-ba9876543210";
  const events = [
    {
      occurred_at: "2026-11-28T08:00:00Z",
      actor: "demo.admin",
      action: "visit.created",
      subject_type: null,
      before: null,
      after: { visitors: 2, site, visitor_type: "visitor", for_self: true, occurrences: 1 },
    },
    {
      occurred_at: "2026-11-28T08:01:00Z",
      actor: "mailer",
      action: "visit_link.issued",
      subject_type: null,
      before: null,
      after: { purpose: "cancel" },
    },
    {
      occurred_at: "2026-11-28T08:02:00Z",
      actor: "mailer",
      action: "visit_link.issued",
      subject_type: null,
      before: null,
      after: { purpose: "sms" },
    },
    {
      occurred_at: "2026-11-28T08:03:00Z",
      actor: "mailer",
      action: "visit_link.issued",
      subject_type: null,
      before: null,
      after: { purpose: "sign" },
    },
    {
      occurred_at: "2026-11-28T08:04:00Z",
      actor: "demo.admin",
      action: "employee_qr.issued",
      subject_type: null,
      before: null,
      after: { revoked: 0 },
    },
    {
      occurred_at: "2026-11-28T08:05:00Z",
      actor: "demo.admin",
      action: "watchlist.alerted",
      subject_type: null,
      before: null,
      after: { alert: other, shared: 1, match: "strict" },
    },
    {
      occurred_at: "2026-11-28T08:06:00Z",
      actor: "demo.admin",
      action: "session.logout",
      subject_type: null,
      before: null,
      after: {},
    },
    {
      occurred_at: "2026-11-28T08:07:00Z",
      actor: "demo.admin",
      action: "site.updated",
      subject_type: null,
      before: null,
      after: { fields: ["name", "time_zone"], name: { from: "Hall", to: "Hall A" }, copied_from: site },
    },
  ];

  for (const [locale, raw] of [
    [
      "fr",
      {
        visitors: "Visiteurs : 2",
        site: "Site : Hall Lausanne",
        self: "Pour soi-même : oui",
        cancel: "Usage : annulation",
        sign: "Usage : signature",
        revoked: "Anciens codes révoqués : 0",
        shared: "Partagé : oui",
        after: "après :",
      },
    ],
    [
      "de",
      {
        visitors: "Besuchende: 2",
        site: "Standort: Hall Lausanne",
        self: "Für sich selbst: ja",
        cancel: "Zweck: Absage",
        sign: "Zweck: Unterschrift",
        revoked: "Frühere Codes widerrufen: 0",
        shared: "Geteilt: ja",
        after: "nachher:",
      },
    ],
    [
      "en",
      {
        visitors: "Visitors: 2",
        site: "Site: Hall Lausanne",
        self: "For oneself: yes",
        cancel: "Purpose: cancellation",
        sign: "Purpose: signature",
        revoked: "Previous codes revoked: 0",
        shared: "Shared: yes",
        after: "after:",
      },
    ],
  ] as const) {
    it(`${locale} : sites nommés, usages et oui/non traduits, aucun identifiant, pas de « après : » vide ni de redite`, async () => {
      vi.mocked(api).mockResolvedValue({
        per_page: 50,
        events,
        actions: [...new Set(events.map((e) => e.action))],
        more: false,
        exportable: false,
        site_names: { [site]: "Hall Lausanne" },
        visitor_type_names: { visitor: "Personne invitée" },
      } as never);
      const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
      await flushPromises();
      const rows = wrapper.findAll("tbody tr").map((r) => r.findAll("td")[3].text());
      const text = rows.join("\n");
      expect(text).toContain(raw.visitors);
      expect(text).toContain(raw.site);
      expect(text).toContain(raw.self);
      expect(text).toContain(raw.cancel);
      expect(text).toContain(raw.sign);
      expect(text).toContain(raw.revoked);
      expect(text).toContain(raw.shared);
      expect(text).toContain("Personne invitée"); // type de visiteur nommé par le serveur, jamais sa clé
      expect(text).not.toMatch(/01a2a0c4|\bcancel\b|\bsign\b|For self|\bfor_self\b|: (visitor|strict)\b/);
      expect(rows[6]).toBe(""); // après {} : rien, pas un « après : » seul
      expect(rows[7]).not.toMatch(/(Nom|Name)[^:]*·\s*(Nom|Name)/);
      expect(rows[7]).not.toContain(site);
      wrapper.unmount();
    });
  }
});

// Relecture du PDF du 28/11 (2.T1, lot C) : « Champs modifiés : Privacy text, Photo enabled, Contractor company stats »,
// « Colors » en anglais brut (repli en mots d'un champ sans libellé) ; « après : Nom : Votre entreprise → Exemple Présenté SA » (« après : »
// devant un avant → après). Tout champ que peuvent citer tenant.updated, site_tenant.updated, site.updated et
// settings.changed a un libellé FR/DE/EN ; « après : » disparaît quand le détail dit déjà avant → après.
const SETTINGS_FIELDS = [
  // Entité (Admin::TenantsController#update)
  "name",
  "colors",
  "locales",
  "default_locale",
  "privacy_text",
  "intranet_visitor_names",
  "photo_enabled",
  "contractor_company_stats",
  "two_factor_required",
  // Site pour l'entité (SiteSettings, Wi-Fi, thème, copie des réglages)
  "default_site",
  "hosts_mode",
  "host_logins",
  "texts",
  "policy_kinds",
  "shared_registry",
  "shared_watchlist",
  "access_control",
  "badge_margin_min",
  "default_access_profile",
  "wifi_enabled",
  "expected_only",
  "reminder_enabled",
  "reminder_at",
  "overstay_alert",
  "overstay_margin_min",
  "parcel_reminder_hours",
  "employee_presence",
  "label_width_mm",
  "label_height_mm",
  "wifi_ssid",
  "wifi_passphrase",
  "wifi_passphrase_pending",
  "logo",
  "background",
  "auto_checkout_at",
  // Exports programmés (settings.changed)
  "scheduled_export",
  "scheduled_export_removed",
  "frequency",
];

describe("Journal : réglages de l'entité et du site nommés en clair (ADM-10, relecture du PDF du 28/11)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each(["fr", "de", "en"])("chaque champ de réglage a un libellé (%s)", async (locale) => {
    const messages = (await import(`@/locales/${locale}.json`)).default as {
      app: { audit: { fields: Record<string, string> } };
    };
    const missing = SETTINGS_FIELDS.filter((key) => !messages.app.audit.fields[key]);
    expect(missing).toEqual([]);
  });

  it("« Champs modifiés : Texte de confidentialité… » et « Nom : Votre entreprise → Exemple Présenté SA » sans « après : » devant", async () => {
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events: [
        {
          occurred_at: "2026-11-28T08:24:31Z",
          actor: "demo.admin",
          action: "tenant.updated",
          subject_type: null,
          before: null,
          after: { fields: ["name"], name: { from: "Votre entreprise", to: "Exemple Présenté SA" } },
        },
        {
          occurred_at: "2026-11-28T08:21:40Z",
          actor: "demo.admin",
          action: "tenant.updated",
          subject_type: null,
          before: null,
          after: { fields: ["privacy_text", "photo_enabled", "contractor_company_stats", "colors"] },
        },
      ],
      actions: ["tenant.updated"],
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    const rows = wrapper.findAll("tbody tr").map((row) => row.text());
    expect(rows[0]).toContain("Nom : Votre entreprise → Exemple Présenté SA");
    expect(rows[0]).not.toContain("après :");
    expect(rows[1]).toContain("Champs modifiés : Texte de confidentialité, Photo des visiteurs");
    expect(rows[1]).not.toMatch(/Privacy text|Photo enabled|Contractor company stats|Colors/);
  });
});

// (ordre d'Axionyx du 28/11, lot C) : un groupe de l'annuaire (« Groupe : cn=…,ou=…,dc=… ») est nommé
// par son nom lisible dans le détail du journal ; l'export CSV garde le DN complet (valeur enregistrée inchangée).
describe("Journal : groupe de l'annuaire nommé (ADM-10, ADM-09)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it("écrit le nom du groupe, échappements décodés, jamais le DN brut", async () => {
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events: [
        {
          ...event,
          action: "group_mapping.created",
          before: null,
          after: { role: "admin", group: "cn=accueil\\2c lausanne,ou=groups,dc=acme,dc=example" },
        },
      ],
      actions: ["group_mapping.created"],
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    const text = wrapper.get("tbody").text();
    expect(text).toContain("accueil, lausanne");
    expect(text).not.toMatch(/cn=|ou=groups|dc=acme/);
  });
});

// Exigences couvertes : ADM-10, SECU-06 (recalage du jeu de démonstration gelé du 28/11) : le journal et
// les signatures sont en ajout seul et gardent leurs dates réelles ; l'écran le dit en clair, dans la langue de l'écran,
// et seulement quand le jeu a été recalé.
describe("Journal : jeu de démonstration recalé", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  const base = { per_page: 50, events: [event], actions: ["sso.configured"], more: false, exportable: false };

  for (const [locale, word] of [
    ["fr", "gardent leurs dates réelles"],
    ["de", "behalten ihre echten Daten"],
    ["en", "keep their real dates"],
  ]) {
    it(`affiche le bandeau du recalage avec les deux dates (${locale})`, async () => {
      vi.mocked(api).mockResolvedValue({
        ...base,
        demo_restored: { from: "2026-11-12T14:00:00Z", to: "2026-11-17T13:00:00Z" },
      } as never);
      const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
      await flushPromises();
      const note = wrapper.get('[data-testid="audit-demo-restored"]').text();
      expect(note).toContain(word);
      expect(note).toMatch(/12/);
      expect(note).toMatch(/17/);
      expect(note).not.toContain("{from}");
    });
  }

  it("n'affiche rien sans recalage", async () => {
    vi.mocked(api).mockResolvedValue(base as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    expect(wrapper.find('[data-testid="audit-demo-restored"]').exists()).toBe(false);
  });
});

// Contrôle d'Axionyx du 28/11 (lot C, c2) : « SMS d'évacuation envoyé » pour 0 SMS. Le journal nomme la demande, la
// Contrôle d'Axionyx du 28/11 (lot C, c2, puis décision de 19h41) : « SMS d'évacuation envoyé » pour 0 SMS. Une ancienne
// ligne evacuation.sms_sent garde son sens d'origine, la DEMANDE (« Envoi du SMS d'évacuation demandé ») ; la remise réelle
// est evacuation.sms_delivered (« SMS d'évacuation envoyés : Envoyés : 2 ») ; l'absence d'envoi dit sa raison. FR, DE, EN.
describe("Journal : SMS d'évacuation fidèle (URG-07)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each([
    [
      "fr",
      "Aucun SMS d'évacuation envoyé",
      "aucun présent joignable avec accord SMS",
      "Envoi du SMS d'évacuation demandé",
      "SMS d'évacuation envoyés",
      "Envoyés : 2",
    ],
    [
      "de",
      "Keine Evakuierungs-SMS gesendet",
      "keine anwesende Person mit SMS-Einwilligung erreichbar",
      "Versand der Evakuierungs-SMS angefordert",
      "Evakuierungs-SMS gesendet",
      "Gesendet: 2",
    ],
    [
      "en",
      "No evacuation SMS sent",
      "no one present reachable with SMS consent",
      "Evacuation SMS requested",
      "Evacuation SMS sent",
      "Sent: 2",
    ],
  ])(
    "%s : 0 SMS et pourquoi ; ancienne ligne « demandé » ; 2 envoyés",
    async (locale, none, reason, requested, delivered, count) => {
      vi.mocked(api).mockResolvedValue({
        per_page: 50,
        events: [
          {
            occurred_at: "2026-11-28T09:32:00Z",
            actor: "s.blanc",
            action: "evacuation.sms_none",
            subject_type: null,
            before: null,
            after: {
              drill: true,
              queued: 0,
              without_consent: 6,
              without_phone: 0,
              already_sent: 0,
              reason: "no_consent",
            },
          },
          {
            occurred_at: "2026-11-27T09:32:00Z",
            actor: "s.blanc",
            action: "evacuation.sms_sent", // ligne écrite avant le correctif : la demande, avec ses compteurs
            subject_type: null,
            before: null,
            after: { drill: true, queued: 0, without_phone: 0, without_consent: 6 },
          },
          {
            occurred_at: "2026-11-28T09:33:00Z",
            actor: "sms",
            action: "evacuation.sms_delivered",
            subject_type: null,
            before: null,
            after: { drill: false, sent: 2, failed: 0 },
          },
        ],
        actions: ["evacuation.sms_none", "evacuation.sms_sent", "evacuation.sms_delivered"],
        more: false,
        exportable: false,
      } as never);
      const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
      await flushPromises();
      const rows = wrapper.findAll("tbody tr").map((row) => row.text());
      expect(rows[0]).toContain(none);
      expect(rows[0]).toContain(reason);
      expect(rows[0]).not.toMatch(/no_consent/);
      expect(rows[1]).toContain(requested);
      expect(rows[1]).not.toContain(delivered);
      expect(rows[2]).toContain(delivered);
      expect(rows[2]).toContain(count);
    },
  );
});
