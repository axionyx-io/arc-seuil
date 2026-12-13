// Exigences couvertes : V2-17 (part « appearance » : même rendu pour la tablette et le jumeau), V2-18 E1 (un thème
// enregistré en direct ne change pas une tablette qui a une version publiée).
import { describe, expect, it } from "vitest";
import { themeWithAppearance } from "@/kiosk/appearance";
import { applyDesignParts } from "@/kiosk/design/parts";
import "@/kiosk/design/appearance_part";
import type { KioskAppearance, KioskTenant } from "@/kiosk/types";

const live = { colors: { primary: "#123456" }, texts: {}, assets: { logo: "/kiosk/theme/asset?kind=logo" } };
const published: KioskAppearance = {
  layout: { schema: 1, theme: { primary: "#ffd100" } },
  primary_light: "#b09000",
  primary_dark: "#ffd100",
};
const tenant = {
  public_id: "t",
  name: "Acme SA",
  colors: null,
  locales: ["fr"],
  default_locale: "fr",
  theme: live,
} as KioskTenant;

describe("themeWithAppearance", () => {
  it("garde le thème lu en direct tant que rien n'est publié", () => {
    expect(themeWithAppearance(live, null)).toEqual(live);
  });

  it("prend la couleur de la version publiée, pas celle enregistrée en direct, et garde les fichiers", () => {
    expect(themeWithAppearance(live, published)).toEqual({ ...live, colors: { primary: "#ffd100" } });
  });

  it("ignore une couleur malformée (repli sur le thème servi)", () => {
    const bad = { ...published, layout: { schema: 1, theme: { primary: "url(x)" } } };
    expect(themeWithAppearance(live, bad)).toEqual(live);
  });
});

describe("applicateur du jumeau", () => {
  it("applique le brouillon par le même chemin que la tablette", () => {
    const draft = { ...published, layout: { schema: 1, theme: { primary: "#1a56a0" } } };
    const { tenant: shown, unknown } = applyDesignParts(tenant, { appearance: draft });
    expect(unknown).toEqual([]);
    expect(themeWithAppearance(shown.theme, shown.appearance)?.colors.primary).toBe("#1a56a0");
  });
});
