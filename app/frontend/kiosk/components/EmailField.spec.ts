import { describe, expect, it, vi } from "vitest";
import { mount } from "@vue/test-utils";
import EmailField from "./EmailField.vue";
import { createAppI18n } from "@/lib/i18n";

// V2-3 (Axionyx 02/12 : « il n'y a pas d'autocomplétion ») : la frappe n'envoie rien ; seul « Valider » émet l'adresse.
describe("EmailField (V2-3)", () => {
  it("n'émet rien pendant la frappe, sans aucune requête, et seulement à « Valider »", async () => {
    const fetchSpy = vi.fn();
    vi.stubGlobal("fetch", fetchSpy);
    const wrapper = mount(EmailField, { props: { id: "e" }, global: { plugins: [createAppI18n("fr")] } });
    const input = wrapper.get("input");
    expect(input.attributes()).toMatchObject({
      type: "email",
      autocomplete: "off",
      autocapitalize: "off",
      autocorrect: "off",
      spellcheck: "false",
    });
    for (const char of "camille.exempla@exemple.ch") {
      await input.setValue(((input.element as HTMLInputElement).value ?? "") + char);
      await input.trigger("keyup");
    }
    expect(wrapper.emitted("submit")).toBeUndefined();
    expect(fetchSpy).not.toHaveBeenCalled();
    await wrapper.get("form").trigger("submit");
    expect(wrapper.emitted("submit")).toEqual([["camille.exempla@exemple.ch"]]);
    vi.unstubAllGlobals();
  });
});
