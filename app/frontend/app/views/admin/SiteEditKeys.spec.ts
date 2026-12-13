// Exigences couvertes : ADM-03, ADM-16, VIS-14, §7.5 (tour du CDC du 28/11, lot B) : sur la fiche du site, le champ de
// la clé des points de rassemblement et des entrées n'avait pas de libellé visible (on ne voyait que « parvis »,
// « principale ») ; chaque clé a son libellé (label for) et une aide courte reliée au champ.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import SiteEdit from "./SiteEdit.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { testRouter } from "@/test/router";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

function expectVisibleLabel(input: HTMLInputElement, text: string) {
  const label = input.id ? document.querySelector(`label[for="${input.id}"]`) : null;
  expect(label?.textContent?.trim()).toBe(text);
  const hint = document.getElementById(input.getAttribute("aria-describedby") ?? "");
  expect(hint?.textContent).toContain("« _ »");
}

describe("Fiche du site : libellé de la clé des points de rassemblement et des entrées", () => {
  it("chaque clé a un libellé visible relié au champ et une aide courte", async () => {
    setActivePinia(createPinia());
    vi.mocked(api).mockResolvedValue({} as never);
    const wrapper = mount(SiteEdit, {
      props: { id: "new" },
      attachTo: document.body,
      global: {
        plugins: [testRouter(), createAppI18n("fr")],
        stubs: { HostPicker: true, KioskThemePreview: true },
      },
    });
    await flushPromises();
    await wrapper
      .findAll("button")
      .find((b) => b.text() === "Ajouter un point de rassemblement")!
      .trigger("click");
    await wrapper
      .findAll("button")
      .find((b) => b.text() === "Ajouter une entrée")!
      .trigger("click");
    // Repliées sous « Avancé » depuis (AdvancedKeys.spec.ts) : libellé et aide gardés.
    const point = wrapper.get<HTMLInputElement>("#assembly-point-key-0").element;
    const entrance = wrapper.get<HTMLInputElement>("#entrance-key-0").element;
    expectVisibleLabel(point, "Identifiant interne du point");
    expectVisibleLabel(entrance, "Identifiant interne de l'entrée");
    wrapper.unmount();
  });
});
