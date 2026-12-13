// Exigences couvertes : ADM-06 (refonte visuelle 27/11, point 21, constat du robot de parcours « zéro plantage »)
// : les boutons de langue de l'aperçu du règlement ne disaient pas laquelle était affichée (clic sur « FR » déjà choisi :
// rien ne bouge, sans indication). La langue affichée est annoncée (aria-pressed) et change au clic.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import PolicyEdit from "./PolicyEdit.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { testRouter } from "@/test/router";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Règlement : langue de l'aperçu (ADM-06)", () => {
  it("annonce la langue affichée et la change au clic", async () => {
    vi.mocked(api).mockResolvedValue({
      policy: {
        public_id: "p1",
        kind: "internal",
        version: 1,
        active: true,
        title: "Règlement",
        validity_days: 365,
        signatures_count: 0,
        document: null,
        title_i18n: { fr: "Règlement", de: "Reglement", en: "Rules" },
        body_i18n: { fr: "Texte", de: "Text", en: "Text" },
        preview: { fr: "<p>Texte FR</p>", de: "<p>Text DE</p>", en: "<p>Text EN</p>" },
      },
    } as never);
    const wrapper = mount(PolicyEdit, {
      props: { id: "p1" },
      global: {
        plugins: [testRouter(), createAppI18n("fr")],
        stubs: { TranslationsField: true, RouterLink: true },
      },
    });
    await flushPromises();
    const button = (code: string) =>
      wrapper.findAll("[data-testid=policy-preview] button").find((b) => b.text() === code)!;
    expect(button("FR").attributes("aria-pressed")).toBe("true");
    expect(button("DE").attributes("aria-pressed")).toBe("false");
    await button("DE").trigger("click");
    expect(button("DE").attributes("aria-pressed")).toBe("true");
    expect(wrapper.get(".policy-body").text()).toBe("Text DE");
  });
});
