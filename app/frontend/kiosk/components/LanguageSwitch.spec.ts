import { describe, expect, it } from "vitest";
import { mount } from "@vue/test-utils";
import LanguageSwitch from "./LanguageSwitch.vue";
import { createAppI18n } from "@/lib/i18n";

describe("LanguageSwitch (KIO-02)", () => {
  it("affiche chaque langue avec un libellé natif et émet le changement", async () => {
    const wrapper = mount(LanguageSwitch, {
      props: { locales: ["fr", "de", "en"], modelValue: "fr" },
      global: { plugins: [createAppI18n("fr")] },
    });
    const buttons = wrapper.findAll("button");
    expect(buttons.map((b) => b.text())).toEqual(["Français", "Deutsch", "English"]);
    expect(buttons[0].attributes("aria-pressed")).toBe("true");
    expect(wrapper.find("nav").attributes("aria-label")).toBe("Langue"); // nommé dans la langue choisie (audit neutre du 26/11)
    await buttons[1].trigger("click");
    expect(wrapper.emitted("update:modelValue")).toEqual([["de"]]);
    await buttons[0].trigger("click");
    expect(wrapper.emitted("update:modelValue")).toHaveLength(1); // langue déjà active : rien
  });
});
