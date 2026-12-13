// CDC §7.5 ; : le retour d'une action s'affiche à côté de SON bouton.
import { describe, expect, it } from "vitest";
import { defineComponent, h } from "vue";
import { flushPromises, mount } from "@vue/test-utils";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import { createAppI18n } from "@/lib/i18n";
import { ApiError, NetworkError, setLostResponseMessage } from "@/lib/api";

function host(action: () => Promise<unknown>) {
  return defineComponent({
    setup() {
      const fb = useActionFeedback();
      return () =>
        h("div", [
          h("button", { id: "a", onClick: () => fb.run("a", action, "Code généré.") }),
          h(ActionFeedback, { feedback: fb, at: "a" }),
          h("button", { id: "b" }),
          h("p", { id: "slot-b" }, [h(ActionFeedback, { feedback: fb, at: "b" })]),
        ]);
    },
  });
}

describe("ActionFeedback", () => {
  it("annonce le succès à côté du bouton cliqué seulement (zone role=status présente d'avance)", async () => {
    const wrapper = mount(
      host(async () => ({})),
      { global: { plugins: [createAppI18n("fr")] } },
    );
    expect(wrapper.findAll('[role="status"]').length).toBe(2); // zones vivantes posées avant tout message
    await wrapper.get("#a").trigger("click");
    await flushPromises();
    const ok = wrapper.findAll('[data-testid="action-feedback"]').filter((e) => e.text() !== "");
    expect(ok.map((e) => e.text())).toEqual(["Code généré."]);
    expect(wrapper.get("#slot-b").text()).toBe("");
  });

  it("annonce l'échec au même endroit (role=alert), réponse perdue comprise", async () => {
    setLostResponseMessage("Réponse non reçue : vérifiez la connexion.");
    const lost = mount(
      host(() => Promise.reject(new NetworkError("Failed to fetch"))),
      {
        global: { plugins: [createAppI18n("fr")] },
      },
    );
    await lost.get("#a").trigger("click");
    await flushPromises();
    expect(lost.get('[data-testid="action-feedback-error"]').attributes("role")).toBe("alert");
    expect(lost.get('[data-testid="action-feedback-error"]').text()).toContain("Réponse non reçue");
    const refused = mount(
      host(() => Promise.reject(new ApiError(403, {}))),
      {
        global: { plugins: [createAppI18n("fr")] },
      },
    );
    await refused.get("#a").trigger("click");
    await flushPromises();
    expect(refused.get('[data-testid="action-feedback-error"]').text()).not.toBe("");
    expect(refused.get("#slot-b").text()).toBe("");
  });
});
