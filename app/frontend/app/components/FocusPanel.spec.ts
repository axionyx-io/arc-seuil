import { describe, expect, it } from "vitest";
import { defineComponent, h, nextTick, ref } from "vue";
import { mount } from "@vue/test-utils";
import FocusPanel from "./FocusPanel.vue";

// §7.5 (WCAG 2.4.3 ordre de focus, 4.1.2 nom et rôle ; lot 3, B15).
describe("FocusPanel (§7.5)", () => {
  // Bouton qui ouvre le panneau, comme « Arrivé » dans le registre.
  const Host = defineComponent({
    setup() {
      const open = ref(false);
      return () =>
        h("div", [
          h("main", [
            h("button", { id: "opener", onClick: () => (open.value = true) }, "Arrivé"),
            open.value
              ? h(FocusPanel, { title: "Règlement à signer", onCancel: () => (open.value = false) }, () =>
                  h("button", { id: "inside" }, "Confirmer"),
                )
              : null,
          ]),
        ]);
    },
  });

  it("est un dialogue non modal nommé par son titre, qui reçoit le focus à l'ouverture", async () => {
    const wrapper = mount(Host, { attachTo: document.body });
    const opener = wrapper.get("#opener");
    (opener.element as HTMLElement).focus();
    await opener.trigger("click");
    const panel = wrapper.get("[role=dialog]");
    expect(panel.attributes("aria-modal")).toBeUndefined();
    const title = document.getElementById(panel.attributes("aria-labelledby")!);
    expect(title?.textContent).toBe("Règlement à signer");
    expect(document.activeElement).toBe(panel.element);
    wrapper.unmount();
  });

  it("se ferme par Échap et rend le focus au bouton qui l'a ouvert", async () => {
    const wrapper = mount(Host, { attachTo: document.body });
    const opener = wrapper.get("#opener");
    (opener.element as HTMLElement).focus();
    await opener.trigger("click");
    await wrapper.get("#inside").trigger("keydown", { key: "Escape" });
    await nextTick();
    expect(wrapper.find("[role=dialog]").exists()).toBe(false);
    expect(document.activeElement).toBe(opener.element);
    wrapper.unmount();
  });

  it("rend le focus au contenu principal quand le bouton d'origine a disparu", async () => {
    const wrapper = mount(Host, { attachTo: document.body });
    const opener = wrapper.get("#opener");
    (opener.element as HTMLElement).focus();
    await opener.trigger("click");
    opener.element.remove();
    await wrapper.get("#inside").trigger("keydown", { key: "Escape" });
    await nextTick();
    expect(document.activeElement).toBe(wrapper.get("main").element);
    wrapper.unmount();
  });

  // Variante modale (import PDF, V2 point 16, revue pi-M5) : inert derrière, piège de focus, titre h2.
  it("modal : aria-modal, reste de la page inert, Tab boucle dans le panneau, tout est rendu à la fermeture", async () => {
    const outside = document.createElement("button");
    outside.textContent = "Dehors";
    document.body.appendChild(outside);
    outside.focus();
    const wrapper = mount(FocusPanel, {
      props: { title: "Importer", modal: true, heading: 2 },
      slots: { default: '<button id="a">A</button><button id="b">B</button>' },
      attachTo: document.body,
    });
    const panel = wrapper.get("[role=dialog]");
    expect(panel.attributes("aria-modal")).toBe("true");
    expect(panel.find("h2").text()).toBe("Importer");
    expect(outside.hasAttribute("inert")).toBe(true);
    // jsdom ne calcule pas de boîtes : on les simule pour les deux boutons.
    for (const id of ["a", "b"])
      (document.getElementById(id) as HTMLElement).getClientRects = () => [{}] as unknown as DOMRectList;
    const b = document.getElementById("b")!;
    b.focus();
    await panel.trigger("keydown", { key: "Tab" });
    expect(document.activeElement?.id).toBe("a");
    await panel.trigger("keydown", { key: "Tab", shiftKey: true });
    expect(document.activeElement?.id).toBe("b");
    await panel.trigger("keydown", { key: "Escape" });
    expect(wrapper.emitted("cancel")).toHaveLength(1);
    wrapper.unmount(); // le parent retire le panneau sur « cancel »
    expect(outside.hasAttribute("inert")).toBe(false);
    expect(document.activeElement).toBe(outside);
    outside.remove();
  });
});
