// Exigences couvertes : ADM-10, NOT-07, V2-9. Défaut du 3e contrôle au geste du lot B (02/12) : le Journal montrait les
// valeurs brutes de l'accord SMS (« back_office », « reminders », « wifi ») ; chaque valeur est nommée en FR, DE et EN.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import AuditLog from "./AuditLog.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const base = {
  occurred_at: "2026-12-02T21:00:00Z",
  actor: "a.martin",
  subject_type: null,
  before: null,
  action: "visit.sms_consent",
};
const events = [
  { ...base, after: { consent: false, via: "back_office" } },
  { ...base, after: { consent: true, via: "kiosk", scope: "reminders" } },
  { ...base, after: { consent: true, via: "kiosk", scope: "wifi" } },
  { ...base, after: { consent: false, via: "link" } },
];

describe("Journal : accord SMS nommé (ADM-10)", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each([
    ["fr", ["Fiche contact (accueil)", "rappels des prochaines visites", "accès Wi-Fi de cette visite"]],
    ["de", ["Kontaktkarte (Empfang)", "Erinnerungen an die nächsten Besuche", "WLAN-Zugang dieses Besuchs"]],
    ["en", ["Contact record (reception)", "reminders of next visits", "Wi-Fi access for this visit"]],
  ])("aucune valeur brute (%s)", async (locale, labels) => {
    vi.mocked(api).mockResolvedValue({
      per_page: 50,
      events,
      actions: [base.action],
      more: false,
      exportable: false,
    } as never);
    const wrapper = mount(AuditLog, { global: { plugins: [createAppI18n(locale)] } });
    await flushPromises();
    const text = wrapper.get("tbody").text();
    for (const label of labels) expect(text).toContain(label);
    // Valeurs brutes : « back_office » partout ; « reminders » et « wifi » en FR et DE (le libellé anglais contient le mot).
    expect(text).not.toMatch(locale === "en" ? /back_office/ : /back_office|\breminders\b|\bwifi\b/);
  });
});
