// Exigences couvertes : V2 point 16 (import PDF dans chaque éditeur riche du point 15, CDC §16 E1), décision Axionyx
// 08/12 08h22-08h24 : jamais pour le bloc « Texte » du gabarit (profil « layout »), toujours pour long, short et email.
import { describe, expect, it } from "vitest";
import { mount } from "@vue/test-utils";
import { createAppI18n } from "@/lib/i18n";
import { importsPdf, type Profile } from "@/lib/rich_text/schema";
import RichTextEditor from "./RichTextEditor.vue";
import RichTranslationsField from "./RichTranslationsField.vue";

function mountField(profile: Profile, extra: Record<string, unknown> = {}) {
  return mount(RichTranslationsField, {
    props: {
      modelValue: { fr: null },
      locales: ["fr"],
      label: "Texte",
      name: "texte",
      profile,
      context: "policy",
      ...extra,
    },
    global: { plugins: [createAppI18n("fr")] },
  });
}

describe("RichTranslationsField : bouton « Importer un PDF »", () => {
  it("règle par profil : jamais pour « layout », pour long, short et email", () => {
    expect(importsPdf("layout")).toBe(false);
    expect(["long", "short", "email"].map(importsPdf)).toEqual([true, true, true]);
  });

  it.each(["long", "short"] as Profile[])("profil %s : le bouton est proposé", (profile) => {
    expect(mountField(profile).find("[data-testid=rt-import-pdf]").exists()).toBe(true);
  });

  it("importable passé explicitement à false : pas de bouton, même en profil long", () => {
    expect(mountField("long", { importable: false }).find("[data-testid=rt-import-pdf]").exists()).toBe(
      false,
    );
  });
});

// ip-m1 (Axionyx 08h26, défense en profondeur) : l'éditeur monté SEUL suit la même règle par profil ; ip-m2 : profil
// « layout » (bloc « Texte », arrivé avec e12a2014) monté seul et dans le champ traduit → jamais de bouton.
describe("RichTextEditor monté seul : bouton « Importer un PDF » selon le profil", () => {
  function mountEditor(profile: Profile, extra: Record<string, unknown> = {}) {
    return mount(RichTextEditor, {
      props: { modelValue: null, profile, context: "policy", label: "Texte", id: `ed-${profile}`, ...extra },
      global: { plugins: [createAppI18n("fr")] },
    });
  }

  it.each(["long", "short", "email"] as Profile[])("profil %s : le bouton est proposé", (profile) => {
    expect(mountEditor(profile).find("[data-testid=rt-import-pdf]").exists()).toBe(true);
  });

  it("profil layout (bloc « Texte ») : aucun bouton, éditeur seul ou champ traduit", () => {
    expect(mountEditor("layout").find("[data-testid=rt-import-pdf]").exists()).toBe(false);
    const field = mount(RichTranslationsField, {
      props: {
        modelValue: { fr: null },
        locales: ["fr"],
        label: "Texte",
        name: "bloc",
        profile: "layout",
        context: "layout_text",
      },
      global: { plugins: [createAppI18n("fr")] },
    });
    expect(field.find("[data-testid=rt-import-pdf]").exists()).toBe(false);
  });

  it("importable=false explicite : pas de bouton (éditeur de la fenêtre d'import)", () => {
    expect(mountEditor("long", { importable: false }).find("[data-testid=rt-import-pdf]").exists()).toBe(
      false,
    );
  });
});
