// Exigences couvertes : ADM-06, ADM-13, CDC §7.5 (relecture du guide du 29/11, p. 11 et 155) : le
// contraste de la couleur de l'entité s'affichait « 5.43:1 (au moins 4.5:1) » en français. Le rapport et le minimum
// s'écrivent selon la langue de l'interface : « 5,43:1 » et « 4,5:1 » en français et en allemand, « 5.43:1 » et
// « 4.5:1 » en anglais ; écran Entité (TenantSettings) et fonction partagée avec l'écran Site.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import TenantSettings from "./TenantSettings.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
import { contrastRatio, formatRatio } from "@/lib/contrast";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const settings = (primary: string) => ({
  public_id: "t1",
  name: "Acme SA",
  colors: { primary },
  locales: ["fr", "de", "en"],
  default_locale: "fr",
  privacy_text: {},
  supported_locales: ["fr", "de", "en"],
  intranet_visitor_names: false,
  photo_enabled: false,
  contractor_company_stats: false,
  two_factor_required: false,
});

async function contrastText(locale: "fr" | "de" | "en", primary: string): Promise<string> {
  const pinia = createPinia();
  setActivePinia(pinia);
  useSessionStore().boot({
    tenant: { name: "Acme SA", public_id: "t1" },
    user: { name: "A", login: "a" },
    permissions: ["settings.manage"],
    locale,
  } as never);
  vi.mocked(api).mockResolvedValueOnce({ tenant: settings(primary) } as never);
  const wrapper = mount(TenantSettings, { global: { plugins: [pinia, createAppI18n(locale)] } });
  await flushPromises();
  const text = wrapper.find("[data-testid='tenant-contrast-primary']").text();
  wrapper.unmount();
  return text;
}

describe("Contraste affiché selon la langue", () => {
  // #1f4e79 sous du blanc : 8,66:1 (rapport décimal, séparateur de la langue).
  const cases = {
    fr: { ratio: /\b8,66:1/, minimum: "4,5:1" },
    de: { ratio: /\b8,66:1/, minimum: "4,5:1" },
    en: { ratio: /\b8\.66:1/, minimum: "4.5:1" },
  } as const;

  it("formate le rapport avec la virgule en français et en allemand, le point en anglais", () => {
    expect(formatRatio(5.43, "fr")).toBe("5,43");
    expect(formatRatio(5.43, "de")).toBe("5,43");
    expect(formatRatio(5.43, "en")).toBe("5.43");
    expect(formatRatio(4.5, "fr")).toBe("4,5");
    expect(formatRatio(21, "en")).toBe("21");
    expect(formatRatio(contrastRatio("#1f4e79", "#ffffff"), "fr")).toBe("8,66");
  });

  for (const locale of ["fr", "de", "en"] as const) {
    it(`${locale} : rapport et minimum dans le format de la langue, couleur lisible`, async () => {
      const text = await contrastText(locale, "#1f4e79");
      expect(text).toMatch(cases[locale].ratio);
      expect(text).toContain(cases[locale].minimum);
      if (locale === "en") expect(text).not.toMatch(/\d,\d/);
      else expect(text).not.toMatch(/\d\.\d/);
    });
  }
});
