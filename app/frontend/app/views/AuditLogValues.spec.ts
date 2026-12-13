// Exigences couvertes : ADM-10, SECU-06. Garde systémique du Journal : valeurs
// brutes relevées sur la suite complète par bin/audit-values-check. Éléments de tableaux résolus par la clé du tableau,
// permissions et évènements de webhook par leurs écrans, clés de l'entité par le serveur (value_names), classe
// d'exception et statut HTTP construit nommés ; jamais la clé ni le code, en FR, DE et EN.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import AuditLog from "./AuditLog.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const base = { occurred_at: "2026-11-28T19:00:00Z", actor: "b.keller", subject_type: null, before: null };
const events = [
  {
    ...base,
    action: "role.created",
    after: { role: "accueil_etendu", permissions: ["roles.manage"] },
    value_names: { role: { accueil_etendu: "Accueil étendu" } },
  },
  { ...base, action: "api_token.issued", after: { scopes: ["read", "write"] } },
  { ...base, action: "webhook.created", after: { events: ["visit.created"] } },
  { ...base, action: "webhook.failed", after: { reason: "http_502" } },
  { ...base, action: "badge.failed", after: { error: "ArgumentError" } },
  {
    ...base,
    action: "role.granted",
    after: { role_id: 884 },
    value_names: { role_id: { "884": "Accueil étendu" } },
  },
  {
    ...base,
    action: "roll_call.marked",
    after: { point: "parking" },
    value_names: { point: { parking: "Parking nord" } },
  },
];

describe("Journal : tableaux, clés de l'entité et codes construits nommés (ADM-10)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each([
    ["fr", ["Gérer les rôles", "lecture", "écriture", "Visite créée", "Erreur HTTP 502", "Erreur technique"]],
    ["de", ["Lesen", "Schreiben", "HTTP-Fehler 502"]],
    ["en", ["read", "write", "HTTP error 502"]],
  ])("aucune clé ni code brut (%s)", async (locale, labels) => {
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events,
      actions: events.map((e) => e.action),
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
    await flushPromises();
    const text = wrapper.get("tbody").text();
    for (const label of labels) expect(text).toContain(label);
    expect(text).toContain("Accueil étendu");
    expect(text).toContain("Parking nord");
    expect(text).not.toMatch(
      /accueil_etendu|roles\.manage|visit\.created|http_502|ArgumentError|parking|\b884\b/,
    );
  });
});
