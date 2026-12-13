import { describe, expect, it } from "vitest";
import { mount } from "@vue/test-utils";
import TranslationsField from "./TranslationsField.vue";

describe("TranslationsField (ADM-03, KIO-02)", () => {
  it("affiche un champ par langue et émet la valeur fusionnée", async () => {
    const wrapper = mount(TranslationsField, {
      props: { modelValue: { fr: "Hall" }, locales: ["fr", "de"], label: "Lieu d'attente", name: "waiting" },
    });
    const inputs = wrapper.findAll("input");
    expect(inputs.map((i) => i.attributes("lang"))).toEqual(["fr", "de"]);
    expect((inputs[0].element as HTMLInputElement).value).toBe("Hall");
    await inputs[1].setValue("Halle");
    expect(wrapper.emitted("update:modelValue")?.[0]).toEqual([{ fr: "Hall", de: "Halle" }]);
  });

  it("passe en zone de texte multiligne avec la longueur maximale", () => {
    const wrapper = mount(TranslationsField, {
      props: {
        modelValue: {},
        locales: ["en"],
        label: "Notice",
        name: "privacy",
        multiline: true,
        maxlength: 2000,
      },
    });
    expect(wrapper.find("textarea").attributes("maxlength")).toBe("2000");
  });
});
