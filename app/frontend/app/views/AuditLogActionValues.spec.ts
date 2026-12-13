// Exigences couvertes : V2-18 P7 (journal de la publication), ADM-10. Démo V2 du 07/12 (point 18, contrôle du geste) :
// une publication annulée ne dit jamais « visite annulée » ; le libellé propre à l'action passe avant le libellé commun
// du champ, qui reste celui des autres actions. FR, DE, EN.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import AuditLog from "./AuditLog.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const base = { occurred_at: "2026-12-07T16:00:00Z", actor: "b.keller", subject_type: null, before: null };
const events = [
  { ...base, action: "kiosk_release.cancelled", after: { number: 2, reason: "cancelled" } },
  { ...base, action: "kiosk_release.cancelled", after: { number: 3, reason: "replaced" } },
];

describe("Journal : motif propre à l'action (publication annulée, V2-18)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each([
    ["fr", "publication annulée", "visite annulée"],
    ["de", "Veröffentlichung storniert", "Besuch abgesagt"],
    ["en", "publication cancelled", "visit cancelled"],
  ])("%s : « %s », jamais « %s »", async (locale, own, generic) => {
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
    expect(text).toContain(own);
    expect(text.toLowerCase()).not.toContain(generic.toLowerCase());
  });
});
