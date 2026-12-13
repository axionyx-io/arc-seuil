import { describe, expect, it } from "vitest";
import { mount } from "@vue/test-utils";
import { createI18n } from "vue-i18n";
import fr from "@/locales/fr.json";
import de from "@/locales/de.json";
import en from "@/locales/en.json";
import FileInput from "@/components/FileInput.vue";

// CDC §7.5 ; : le champ fichier dans la langue de l'interface ; dates
// et heures restent natives (localisées par <html lang>).
const i18n = (locale: string) => createI18n({ legacy: false, locale, messages: { fr, de, en } });

describe("FileInput", () => {
  it.each([
    ["fr", "Choisir un fichier", "Aucun fichier choisi"],
    ["de", "Datei auswählen", "Keine Datei ausgewählt"],
    ["en", "Choose a file", "No file selected"],
  ])(
    "bouton et nom du fichier en %s, champ natif libellé par l'écran et focalisable",
    async (locale, choose, none) => {
      let seen = "";
      const wrapper = mount(FileInput, {
        attrs: {
          id: "f",
          accept: ".csv",
          onChange: (e: Event) => (seen = (e.target as HTMLInputElement).files?.[0]?.name ?? ""),
        },
        global: { plugins: [i18n(locale)] },
      });
      const native = wrapper.get("input#f");
      expect(native.attributes("type")).toBe("file");
      expect(native.attributes("accept")).toBe(".csv");
      expect(native.attributes("tabindex")).toBeUndefined();
      expect(wrapper.get(".file-input__button").text()).toBe(choose);
      expect(wrapper.get(".file-input__button").attributes("aria-hidden")).toBe("true");
      expect(wrapper.get(".file-input__name").text()).toBe(none);
      expect(native.attributes("aria-describedby")).toBe(wrapper.get(".file-input__name").attributes("id"));
      const file = new File(["a"], "groupe.csv", { type: "text/csv" });
      Object.defineProperty(native.element, "files", { value: [file], configurable: true });
      await native.trigger("change");
      expect(seen).toBe("groupe.csv");
      expect(wrapper.get(".file-input__name").text()).toBe("groupe.csv");
      (wrapper.vm as unknown as { clear(): void }).clear();
      await wrapper.vm.$nextTick();
      expect(wrapper.get(".file-input__name").text()).toBe(none);
    },
  );
});
