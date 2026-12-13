// Exigences couvertes : ADM-10 (journal d'audit filtrable et lisible), CDC §7.5 (FR, DE, EN).
// (ordre d'Axionyx du 28/11, lot C ; robot zéro plantage) : le Journal affichait tels quels « employee_presence » et
// « evacuation_report ». Cette spec parcourt TOUT le catalogue (app/audit_catalog.json, tiré du code par
// `bin/rails seuil:audit_catalog`, fraîcheur vérifiée par spec/lib/seuil/audit_catalog_spec.rb) : chaque action, chaque
// famille, chaque type d'objet, chaque champ et chaque valeur écrite par Seuil::Audit.record s'affiche nommé dans
// chaque langue, jamais sous son identifiant.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import AuditLog from "./AuditLog.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import catalog from "@/app/audit_catalog.json";
import fr from "@/locales/fr.json";
import de from "@/locales/de.json";
import en from "@/locales/en.json";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

type Tree = Record<string, unknown>;
const LOCALES: [string, Tree][] = [
  ["fr", fr as Tree],
  ["de", de as Tree],
  ["en", en as Tree],
];
const audit = (messages: Tree) => (messages.app as Tree).audit as Record<string, Record<string, unknown>>;
const sep = (messages: Tree) => audit(messages).field_separator as unknown as string;
const values = catalog.values as Record<string, string[]>;
const pairs = Object.entries(values).flatMap(([key, list]) => list.map((value) => [key, value] as const));

async function render(locale: string, events: unknown[]) {
  vi.mocked(api).mockResolvedValue({
    per_page: 1000,
    events,
    actions: catalog.actions,
    more: false,
    exportable: false,
  } as never);
  const wrapper = mount(AuditLog, { attachTo: document.body, global: { plugins: [createAppI18n(locale)] } });
  await flushPromises();
  return wrapper;
}
const event = (
  action: string,
  after: Record<string, unknown> | null,
  subject_type: string | null = null,
) => ({
  occurred_at: "2026-11-27T20:00:00Z",
  actor: "b.keller",
  action,
  subject_type,
  before: null,
  after,
});

afterEach(() => {
  document.body.innerHTML = "";
});

describe.each(LOCALES)("Journal en %s : tout le catalogue est nommé", (locale, messages) => {
  it("chaque action et chaque famille a son libellé", () => {
    const labels = audit(messages).labels;
    const families = audit(messages).family_labels;
    expect(catalog.actions.filter((a) => !(a.replaceAll(".", "_") in labels))).toEqual([]);
    const all = [...new Set(catalog.actions.map((a) => a.split(".")[0]))];
    expect(all.filter((f) => !(f in families))).toEqual([]);
  });

  it("chaque champ écrit au journal a son libellé (jamais « Employee presence » tiré de la clé)", () => {
    const fields = audit(messages).fields;
    expect(catalog.fields.filter((f) => !(f in fields))).toEqual([]);
  });

  it("aucune action ne s'affiche sous son identifiant ; le type d'objet ne change jamais l'affichage", async () => {
    const plain = (
      await render(
        locale,
        catalog.actions.map((a) => event(a, null)),
      )
    )
      .get("tbody")
      .text();
    document.body.innerHTML = "";
    const subjects = catalog.subject_types;
    const typed = await render(
      locale,
      catalog.actions.map((a, i) => event(a, null, subjects[i % subjects.length])),
    );
    expect(typed.get("tbody").text()).toBe(plain);
    const raw = catalog.actions.filter((code) =>
      new RegExp(`(^|[^\\w.])${code.replaceAll(".", "\\.")}(?![\\w.])`).test(plain),
    );
    expect(raw).toEqual([]);
  });

  it("chaque valeur écrite par Seuil::Audit.record s'affiche par son libellé (employee_presence, evacuation_report…)", async () => {
    const tree = audit(messages);
    const label = (key: string, value: string) =>
      (key === "scope"
        ? (tree.scope_values as Record<string, string>)
        : ((tree.values as Tree)[key] as Record<string, string> | undefined))?.[value];
    expect(pairs.filter(([key, value]) => !label(key, value)).map(([k, v]) => `${k}=${v}`)).toEqual([]);
    const wrapper = await render(
      locale,
      pairs.map(([key, value]) => event("export.created", { [key]: value })),
    );
    const rows = wrapper.findAll("tbody tr");
    expect(rows).toHaveLength(pairs.length);
    const wrong = pairs
      .map(
        ([key, value], i) => [`${key}=${value}`, rows[i].findAll("td")[3].text(), label(key, value)] as const,
      )
      .filter(([, shown, expected]) => !shown.endsWith(`: ${expected}`))
      .map(([pair, shown]) => `${pair} → ${shown}`);
    expect(wrong).toEqual([]);
  });

  // Robot zéro plantage du 28/11 (Journal en allemand, demo.admin) : familles que le catalogue ne couvrait pas.
  it("(a) chaque nom de champ d'une liste « champs modifiés » a son libellé et s'affiche par lui", async () => {
    const fields = audit(messages).fields as Record<string, string>;
    expect(catalog.changed_fields.filter((f) => !(f in fields))).toEqual([]);
    const wrapper = await render(
      locale,
      catalog.changed_fields.map((f) => event("visitor_type.updated", { fields: [f] })),
    );
    const rows = wrapper.findAll("tbody tr");
    const wrong = catalog.changed_fields
      .map((f, i) => [f, rows[i].findAll("td")[3].text()] as const)
      .filter(([f, cell]) => !cell.endsWith(`${fields.fields}${sep(messages)}${fields[f]}`))
      .map(([f, cell]) => `${f} → ${cell}`);
    expect(wrong).toEqual([]);
  });

  it("(b) chaque gabarit d'envoi (e-mails, SMS, Teams) s'affiche par son libellé", async () => {
    const templates = ((messages.app as Tree).notifications as Tree).templates as Record<string, string>;
    expect(catalog.templates.filter((t) => !templates[t.replace(".", "_")])).toEqual([]);
    const wrapper = await render(
      locale,
      catalog.templates.map((t) => event("email_template.updated", { template: t })),
    );
    const rows = wrapper.findAll("tbody tr");
    const raw = catalog.templates.filter((t, i) => !rows[i].text().includes(templates[t.replace(".", "_")]));
    expect(raw).toEqual([]);
  });

  it("(c) le geste d'un lien visiteur (visit_link.shown : copié, ouvert) s'affiche par son libellé", () => {
    expect(values.mode).toEqual(["copy", "open"]);
    const modes = (audit(messages).values as Tree).mode as Record<string, string>;
    expect(values.mode.filter((m) => !modes?.[m])).toEqual([]);
  });

  it("(d) la clé d'un champ de formulaire ou d'un type cité s'affiche par le nom que donne le serveur", async () => {
    const wrapper = await render(locale, [
      {
        ...event("form_field.updated", { key: "first_name", fields: ["requirement"] }),
        key_labels: { first_name: "Vorname" },
      },
    ]);
    const cell = wrapper.get("tbody tr").findAll("td")[3].text();
    const fields = audit(messages).fields as Record<string, string>;
    expect(cell).toContain(`${fields.key}${sep(messages)}Vorname`);
    expect(cell).toContain(`${fields.fields}${sep(messages)}${fields.requirement}`);
    expect(cell).not.toContain("first_name");
  });

  it("(e) avant et après toujours séparés, préfixes suivis d'une espace ; acteurs techniques nommés", async () => {
    const before = audit(messages).before as unknown as string;
    const after = audit(messages).after as unknown as string;
    const wrapper = await render(locale, [
      {
        ...event("retention_rule.updated", { data_type: "visits", days: 30 }),
        before: { data_type: "visits", days: 365 },
      },
      event("email_template.updated", { template: "teams.visitor_arrived" }),
      ...catalog.actors.map((actor) => ({ ...event("export.created", null), actor })),
    ]);
    const rows = wrapper.findAll("tbody tr");
    const both = rows[0].findAll("td")[3].text();
    expect(both).toContain(`${before} `);
    expect(both).toMatch(new RegExp(`365 [·—|;] ${after.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")} `));
    expect(rows[1].findAll("td")[3].text()).toContain(`${after} `);
    const actors = audit(messages).actors as Record<string, string>;
    const shown = rows.slice(2).map((r) => r.findAll("td")[1].text());
    expect(catalog.actors.filter((a, i) => shown[i] !== actors?.[a])).toEqual([]);
  });

  // Contrôle d'Axionyx du 28/11 sur d47b31f8 : rapport d'évacuation en anglais brut, « daily_passphrase », « mailer ».
  it("(f) le rapport d'évacuation s'affiche par ses libellés et ses points nommés", async () => {
    const fields = audit(messages).fields as Record<string, string>;
    const report = { people: 3, safe: 0, left: 0, missing: 3, duration_s: 3, points: { parvis: 2 } };
    const wrapper = await render(locale, [
      { ...event("evacuation.ended", { drill: true, report }), key_labels: { parvis: "Parvis nord" } },
    ]);
    const cell = wrapper.get("tbody tr").findAll("td")[3].text();
    for (const key of ["people", "safe", "left", "missing", "duration_s", "points"])
      expect(cell).toContain(fields[key]);
    expect(cell).toContain(`Parvis nord${sep(messages)}2`);
    // Rapport sans point pointé : « — » après le libellé (geste réel du 28/11 : « Points de rassemblement » seul).
    const empty = await render(locale, [event("evacuation.ended", { report: { people: 0, points: {} } })]);
    expect(empty.get("tbody tr").findAll("td")[3].text()).toContain(`${fields.points}${sep(messages)}—`);
    expect(cell).not.toMatch(/duration_s|Duration s\b|\bparvis\b/);
    if (locale !== "en") expect(cell).not.toMatch(/\b(People|Safe|Missing)\b/);
  });

  // Geste réel du 28/11 (Wi-Fi du jour sans SSID) : « Motif : Error » brut ; une classe d'erreur inconnue est générique.
  it("(g) le motif tiré d'une classe d'erreur s'affiche nommé, jamais le nom de la classe", async () => {
    const reasons = (audit(messages).values as Tree).reason as Record<string, string>;
    const wrapper = await render(locale, [
      event("wifi.failed", { reason: "Error" }),
      event("wifi.failed", { reason: "TimeoutError" }),
    ]);
    const rows = wrapper.findAll("tbody tr").map((r) => r.findAll("td")[3].text());
    expect(rows[0]).toContain(reasons.Error);
    expect(rows[1]).toContain(audit(messages).technical_error as unknown as string);
    expect(rows.join(" ")).not.toMatch(/\b(Error|TimeoutError)\b/);
  });

  // Contrôle d'Axionyx du 28/11 (19h33) : « Standort : » en allemand, « Site : » en anglais — l'espace avant les
  // deux-points est la typographie FRANÇAISE ; le séparateur vient de la langue.
  it("(h) le séparateur « champ : valeur » suit la langue (espace avant « : » en français seulement)", async () => {
    const wrapper = await render(locale, [event("export.created", { format: "csv" })]);
    const cell = wrapper.get("tbody tr").findAll("td")[3].text();
    const format = (audit(messages).fields as Record<string, string>).format;
    expect(cell).toContain(locale === "fr" ? `${format} : CSV` : `${format}: CSV`);
    if (locale !== "fr") expect(cell).not.toMatch(/\S :/);
  });

  // Geste réel du 28/11 : « Règlement : paper », « Format : json », « Genre Sécurité » collé, acteur « — ».
  it("(i) règlement papier, format écran, valeurs imbriquées séparées, acteur système nommé", async () => {
    const values = audit(messages).values as Record<string, Record<string, string>>;
    const fields = audit(messages).fields as Record<string, string>;
    const wrapper = await render(locale, [
      { ...event("check_in.arrived", { policy: "paper", via: "desk" }), actor: null },
      event("export.created", { type: "evacuation_report", format: "json" }),
      event("policy.paper_acknowledged", { policies: [{ kind: "safety", version: 1 }] }),
      { ...event("notification.queued", { template: "visitor_mailer.wifi" }), actor: "" },
    ] as never[]);
    const rows = wrapper.findAll("tbody tr");
    const cell = (i: number) => rows[i].findAll("td")[3].text();
    expect(cell(0)).toContain(`${fields.policy}${sep(messages)}${values.policy.paper}`);
    expect(cell(0)).toContain(values.via.desk);
    expect(cell(1)).toContain(`${fields.format}${sep(messages)}${values.format.json}`);
    expect(cell(2)).toContain(`${fields.kind}${sep(messages)}${values.kind.safety}`);
    // En anglais, « paper » ou « Safety » sont les libellés eux-mêmes ; « json » n'est jamais montré.
    if (locale !== "en")
      expect(rows.map((r) => r.findAll("td")[3].text()).join(" ")).not.toMatch(
        /\b(paper|json|desk|safety)\b/,
      );
    expect(cell(1)).not.toContain("json");
    const system = (audit(messages).actors as Record<string, string>).system;
    expect([rows[0], rows[3]].map((r) => r.findAll("td")[1].text())).toEqual([system, system]);
  });

  // Contrôle d'Axionyx du 28/11 (20h04, RGPD-02) : purge « Kiosk remote sessions : 0 · Date limite : 2025-11-28 ».
  it("(j) chaque compteur de la purge libellé, date limite au format de la langue", async () => {
    const fields = audit(messages).fields as Record<string, string>;
    const counters = [
      "invitations",
      "kiosk_remote_sessions",
      "visits_deleted",
      "signature_images_erased",
      "employee_presences",
    ];
    const wrapper = await render(locale, [
      {
        ...event("purge.executed", {
          ...Object.fromEntries(counters.map((c) => [c, 0])),
          cutoff: "2025-11-28",
        }),
        actor: "retention",
      },
    ]);
    const cell = wrapper.get("tbody tr").findAll("td")[3].text();
    for (const c of counters) expect(cell).toContain(`${fields[c]}${sep(messages)}0`);
    expect(cell).not.toContain("2025-11-28");
    expect(cell).toContain({ fr: "28 nov. 2025", de: "28. Nov. 2025", en: "28 Nov 2025" }[locale]);
  });
});

// Contrôle d'Axionyx du 28/11 : « Terminal aktiviert » ; le produit nomme la borne « Kiosk » en allemand partout.
describe("terme allemand de la borne", () => {
  it("de.json ne dit jamais « Terminal »", () => {
    expect(JSON.stringify(de)).not.toMatch(/Terminal/);
  });
});
