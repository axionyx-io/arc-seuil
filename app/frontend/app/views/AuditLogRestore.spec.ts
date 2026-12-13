// Exigences couvertes : V2-18 (retour arrière de la tablette), ADM-10. Décision Axionyx du 02/12
// 22h55 : l'évènement reste « kiosk_release.published » avec origin=restore ; le détail dit « Retour à la version X
// (publiée le …) » en FR, DE et EN, jamais « Du : 1 », « Avant : 1 » ni l'objet brut.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import AuditLog from "./AuditLog.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const event = {
  occurred_at: "2026-12-02T21:00:00Z",
  actor: "b.keller",
  subject_type: null,
  before: null,
  action: "kiosk_release.published",
  after: { number: 4, origin: "restore", restored: { number: 1, published_at: "2026-12-01T07:30:00Z" } },
};

describe("Journal : retour arrière de la tablette", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each([
    ["fr", "Retour à la version n°1 (publiée le ", "retour à une version précédente"],
    ["de", "Rückkehr zur Version Nr. 1 (veröffentlicht am ", "Rückkehr zu einer früheren Version"],
    ["en", "Rollback to version no. 1 (published on ", "rollback to an earlier version"],
  ])("dit la version reprise et sa date (%s)", async (locale, phrase, origin) => {
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events: [event],
      actions: [event.action],
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
    await flushPromises();
    const text = wrapper.get("tbody").text();
    expect(text).toContain(phrase);
    expect(text).toMatch(/2026|26/);
    expect(text).toContain(origin);
    expect(text).not.toMatch(/\[object Object\]|published_at|restored|Du : 1|Avant : 1/);
  });

  // Remarque du geste 99e33792 : la version en service complétée ne se dit pas « version n°1 ».
  it.each([
    ["fr", "version complétée automatiquement (réglages en service, aucun changement à l'écran)"],
    ["de", "automatisch ergänzte Version (aktive Einstellungen, keine Änderung am Bildschirm)"],
    ["en", "version completed automatically (settings in service, no change on screen)"],
  ])("nomme la complétion automatique sans la confondre avec la n°1 (%s)", async (locale, label) => {
    const completed = { ...event, actor: null, after: { number: 4, origin: "completed" } };
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events: [completed],
      actions: [completed.action],
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
    await flushPromises();
    const text = wrapper.get("tbody").text();
    expect(text).toContain(label);
    expect(text).toContain("4");
    expect(text).not.toMatch(/n°1|Nr\. 1|no\. 1|completed\b(?! automatically)/);
  });
});
