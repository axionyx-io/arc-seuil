// Exigences couvertes : NOT-07, VIS-10, V2-9. Décisions d'Axionyx du 02/12 (libellé du carnet ; 23h18) : le carnet dit
// EXACTEMENT l'usage et la visite de chaque accord SMS (Wi-Fi d'une visite, rappel et Wi-Fi d'une visite par le lien,
// rappels durables), l'état d'un retrait, et le téléphone de la fiche masqué, en FR, DE et EN.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import { createMemoryHistory, createRouter } from "vue-router";
import Visitors from "./Visitors.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const row = (id: string, sms: object, extra: object = {}) => ({
  public_id: id,
  first_name: "Marie",
  last_name: id,
  company: null,
  email: null,
  phone: null,
  phone_masked: null,
  book: "shared",
  owner: null,
  sms_consent_active: true,
  ...extra,
  sms,
});
const visitors = [
  row("Wifi", {
    reminders_at: null,
    withdrawn_at: null,
    visits: [{ date: "2026-12-03T09:00:00Z", scope: "wifi" }],
  }),
  row("Lien", {
    reminders_at: null,
    withdrawn_at: null,
    visits: [{ date: "2026-12-04T09:00:00Z", scope: "visit" }],
  }),
  row(
    "Durable",
    { reminders_at: "2026-12-01T09:00:00Z", withdrawn_at: null, visits: [] },
    { phone_masked: "+41 •• ••• •• 67" },
  ),
  row(
    "Retire",
    { reminders_at: null, withdrawn_at: "2026-12-02T09:00:00Z", visits: [] },
    { sms_consent_active: false },
  ),
];

async function texts(locale: string) {
  setActivePinia(createPinia());
  useSessionStore().boot({
    permissions: ["visits.create_any", "visitors.read_all"],
    time_zone: "Europe/Zurich",
  } as never);
  vi.mocked(api).mockImplementation(
    async () => structuredClone({ visitors, more: false, per_page: 20, total: 4 }) as never,
  );
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/:p(.*)*", component: { template: "<div/>" } }],
  });
  const wrapper = mount(Visitors, { global: { plugins: [createAppI18n(locale), router] } });
  await flushPromises();
  const byRow = Object.fromEntries(
    wrapper.findAll("tbody tr").map((tr) => [tr.attributes("data-visitor"), tr.text()]),
  );
  wrapper.unmount();
  return byRow;
}

describe("Carnet : libellé exact de chaque accord SMS", () => {
  afterEach(() => {
    document.body.innerHTML = "";
  });

  it.each([
    [
      "fr",
      "Wi-Fi par SMS, cette visite seulement",
      "Rappel et Wi-Fi par SMS pour la visite du",
      "Rappels par SMS acceptés le",
      "Accord SMS retiré le",
    ],
    [
      "de",
      "WLAN per SMS, nur dieser Besuch",
      "Erinnerung und WLAN per SMS für den Besuch vom",
      "Erinnerungen per SMS akzeptiert am",
      "SMS-Zustimmung zurückgezogen am",
    ],
    [
      "en",
      "Wi-Fi by SMS, this visit only",
      "Reminder and Wi-Fi by SMS for the visit on",
      "SMS reminders accepted on",
      "SMS consent withdrawn on",
    ],
  ])("%s", async (locale, wifi, link, durable, withdrawn) => {
    const rows = await texts(locale);
    expect(rows.Wifi).toContain(wifi);
    expect(rows.Lien).toContain(link);
    expect(rows.Durable).toContain(durable);
    expect(rows.Durable).toContain("+41 •• ••• •• 67");
    expect(rows.Retire).toContain(withdrawn);
    expect(rows.Wifi).not.toContain(durable);
    expect(rows.Retire).not.toMatch(/Retirer|Withdraw|zurückziehen/);
  });
});
