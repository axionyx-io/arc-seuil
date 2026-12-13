// Exigences couvertes : KIO-02 (FR, DE, EN), CDC §7.5 (langues), PC3 (heures dans le fuseau du site ou de
// l'entité). (ordre d'Axionyx du 28/11, lot C) : les formats de date de vue-i18n (d()) n'avaient
// pas été revus après e87bcb4a. d() rend « en » au format américain (« Nov 27, 2026, 09:30 PM ») et dans le fuseau du
// NAVIGATEUR. Toute date affichée passe par lib/datetime (en-GB pour l'anglais, fuseau du site ou de l'entité).
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import type { Component } from "vue";
import * as i18nModule from "@/lib/i18n";
import { createAppI18n, SUPPORTED_LOCALES } from "@/lib/i18n";
import { api } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
import type { AppContext } from "@/app/types";
import Webhooks from "@/app/views/admin/Webhooks.vue";
import ApiTokens from "@/app/views/admin/ApiTokens.vue";
import EmployeePresencePanel from "@/app/components/EmployeePresencePanel.vue";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

// Fichiers qui ont le droit d'appeler Intl directement : les fonctions de formatage elles-mêmes.
const FORMATTERS = new Set(["./datetime.ts", "./zoned.ts", "./recurrence.ts"]);
const sources = import.meta.glob<string>(
  [
    "../app/**/*.{vue,ts}",
    "../kiosk/**/*.{vue,ts}",
    "../visit/**/*.{vue,ts}",
    "../components/**/*.{vue,ts}",
    "../lib/**/*.ts",
    "../entrypoints/*.ts",
  ],
  { query: "?raw", import: "default", eager: true },
);

describe("dates : une seule source de formatage", () => {
  it("aucune vue n'appelle d() de vue-i18n, toLocale*String ni Intl.DateTimeFormat en direct", () => {
    const offenders: string[] = [];
    for (const [path, source] of Object.entries(sources)) {
      if (path.endsWith(".spec.ts") || path.endsWith("_testing.ts") || FORMATTERS.has(path)) continue;
      const code = source.replace(/\/\/.*$/gm, "");
      if (/(?:^|[^\w.$])\$?d\(\s*new Date/.test(code)) offenders.push(`${path} : d()`);
      if (/\{[^}]*\bd\b[^}]*\}\s*=\s*useI18n\(/.test(code)) offenders.push(`${path} : d de useI18n`);
      if (/setDateTimeFormat|datetimeFormats/.test(code)) offenders.push(`${path} : formats vue-i18n`);
      if (/\.toLocale(?:Date|Time)?String\(/.test(code)) offenders.push(`${path} : toLocale*String`);
      if (/new Intl\.DateTimeFormat\(/.test(code)) offenders.push(`${path} : Intl.DateTimeFormat`);
    }
    expect(offenders).toEqual([]);
  });
});

// 2026-11-27T20:30:00Z = 28 nov. 2026, 05:30 à Tokyo : un fuseau choisi loin de celui de la machine de test pour que
// le fuseau du navigateur ne passe jamais pour celui de l'entité.
const AT = "2026-11-27T20:30:00Z";
function mountIn(component: Component, locale: string, served: unknown) {
  vi.mocked(api).mockResolvedValue(structuredClone(served) as never);
  const pinia = createPinia();
  setActivePinia(pinia);
  useSessionStore().boot({
    user: { name: "Hugo Perrin" },
    tenant: { public_id: "t1", name: "Acme SA" },
    permissions: [],
    time_zone: "Asia/Tokyo",
  } as unknown as AppContext);
  // Comme entrypoints/app.ts : les formats de vue-i18n, s'il y en a, sont posés pour chaque langue.
  const i18n = createAppI18n(locale);
  const formats = (i18nModule as Record<string, unknown>).APP_DATETIME_FORMATS;
  if (formats) for (const l of SUPPORTED_LOCALES) i18n.global.setDateTimeFormat(l, formats as never);
  return mount(component, { attachTo: document.body, global: { plugins: [pinia, i18n] } });
}
const webhooks = {
  webhooks: [],
  events: ["check_in.arrived"],
  deliveries: [
    {
      id: "d1",
      webhook: "w1",
      event: "check_in.arrived",
      status: "delivered",
      attempts: 1,
      error: null,
      at: AT,
    },
  ],
};
const tokens = {
  api_tokens: [
    {
      public_id: "k1",
      name: "Intranet",
      scopes: ["read"],
      expires_at: AT,
      last_used_at: AT,
      revoked_at: null,
      created_at: AT,
    },
  ],
};
// V2-1 (décision M4) : « Ma présence » ne montre plus de QR personnel, ni sa date de validité ; une ancienne réponse qui
// en porterait un ne s'affiche pas.
const presence = {
  sites: [{ public_id: "s1", name: "Lausanne", present: false }],
  qr: { issued_at: AT, expires_at: AT },
};

afterEach(() => {
  document.body.innerHTML = "";
});

describe.each([
  ["en", /28 Nov 2026,? 05:30/, /28 November 2026/],
  ["fr", /28 nov\. 2026,? 05:30/, /28 novembre 2026/],
  ["de", /28\. Nov\. 2026,? 05:30/, /28\. November 2026/],
])("dates du back-office en %s : jour avant mois, 24 h, fuseau de l'entité", (locale, long, date) => {
  const american = /Nov 27|Nov 28|\b(AM|PM)\b|11\/2[78]\/|20:30|21:30/;
  it("Webhooks : heure d'une livraison", async () => {
    const wrapper = mountIn(Webhooks, locale, webhooks);
    await flushPromises();
    const text = wrapper.get('[data-testid="webhook-deliveries"]').text();
    expect(text).toMatch(long);
    expect(text).not.toMatch(american);
  });
  it("Jetons d'API : échéance et dernière utilisation", async () => {
    const wrapper = mountIn(ApiTokens, locale, tokens);
    await flushPromises();
    const text = wrapper.get('[data-testid="api-token-rows"]').text();
    expect(text).toMatch(long);
    expect(text).not.toMatch(american);
  });
  it("Ma présence : aucun QR personnel ni date de validité (V2-1, M4)", async () => {
    const wrapper = mountIn(EmployeePresencePanel, locale, presence);
    await flushPromises();
    const panel = wrapper.get('[data-testid="employee-presence"]');
    expect(panel.text()).toContain("Lausanne");
    expect(panel.text()).not.toMatch(date);
    expect(panel.text()).not.toMatch(/QR/);
    expect(panel.find("img").exists()).toBe(false);
  });
});
