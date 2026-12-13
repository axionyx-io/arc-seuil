import { describe, expect, it } from "vitest";
import { applyDesignParts } from "@/kiosk/design/parts";
import "@/kiosk/design/texts_part";
import type { KioskTenant } from "@/kiosk/types";

// V2 point 15 : la part « texts » du Studio pose les textes du brouillon là où la tablette les lit.
describe("part texts du jumeau", () => {
  const tenant = {
    public_id: "t1",
    name: "Acme SA",
    colors: null,
    locales: ["fr", "de", "en"],
    default_locale: "fr",
    theme: { colors: {}, texts: { welcome: { fr: "Ancien" } }, assets: { logo: "/logo" } },
    site_texts: { instructions: { fr: "Ancienne consigne" } },
  } as KioskTenant;

  it("remplace accueil/au revoir (theme) et consignes (site_texts), texte et HTML, sans toucher au reste", () => {
    const { tenant: shown, unknown } = applyDesignParts(tenant, {
      texts: {
        site: { welcome: { fr: "Bienvenue" }, instructions: { fr: "Badge visible" } },
        site_html: { welcome: { fr: "<p><strong>Bienvenue</strong></p>" } },
      },
    });
    const out = shown as KioskTenant & {
      site_texts_html?: Record<string, unknown>;
      theme: { texts_html?: Record<string, unknown> };
    };
    expect(unknown).toEqual([]);
    expect(out.theme?.texts.welcome).toEqual({ fr: "Bienvenue" });
    expect(out.theme?.texts.farewell).toEqual({});
    expect(out.theme?.texts_html?.welcome).toEqual({ fr: "<p><strong>Bienvenue</strong></p>" });
    expect(out.theme?.assets).toEqual({ logo: "/logo" });
    expect(out.site_texts?.instructions).toEqual({ fr: "Badge visible" });
    expect(out.site_texts?.waiting_area).toEqual({});
    expect(out.site_texts_html?.instructions).toEqual({});
    expect(tenant.theme?.texts.welcome).toEqual({ fr: "Ancien" }); // entité servie intacte
  });

  it("ignore une part sans textes du site", () => {
    expect(applyDesignParts(tenant, { texts: {} }).tenant).toBe(tenant);
  });
});
