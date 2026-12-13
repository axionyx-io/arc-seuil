// Exigences couvertes : DISP-02, §7.5, VIS-02 (décision d'Axionyx du 28/11, lot C). Sur la démo, la réponse de
// GET /app/hosts?q=… servie par Rails n'a jamais atteint le navigateur : le sélecteur d'hôte restait VIDE sans rien
// dire, comme s'il n'y avait aucun hôte. Une lecture qui échoue dit « Réponse non reçue » et propose « Réessayer ».
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import VisitHostPicker from "./VisitHostPicker.vue";
import { createAppI18n } from "@/lib/i18n";
import { api, NetworkError } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

async function typeQuery(wrapper: ReturnType<typeof mount>, value: string) {
  await wrapper.find("#host").setValue(value);
  await wrapper.find("#host").trigger("input");
  vi.advanceTimersByTime(300);
  await flushPromises();
}

describe("VisitHostPicker : réponse perdue (DISP-02)", () => {
  afterEach(() => {
    vi.useRealTimers();
    vi.mocked(api).mockReset();
    document.body.innerHTML = "";
  });

  it("dit « Réponse non reçue » au lieu d'une liste vide muette, puis « Réessayer » relance la recherche", async () => {
    vi.useFakeTimers();
    vi.mocked(api).mockRejectedValueOnce(new NetworkError("Failed to fetch"));
    vi.mocked(api).mockResolvedValueOnce({ hosts: [{ login: "m.roux", name: "Marc Roux" }] } as never);
    const wrapper = mount(VisitHostPicker, {
      props: { inputId: "host" },
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")] },
    });
    await typeQuery(wrapper, "Rou");
    const alert = wrapper.find('[role="alert"]');
    expect(alert.exists()).toBe(true);
    expect(alert.text()).toContain("Réponse non reçue");
    const retry = wrapper.findAll("button").find((b) => b.text() === "Réessayer");
    expect(retry, "bouton Réessayer").toBeTruthy();
    await retry!.trigger("click");
    vi.advanceTimersByTime(300);
    await flushPromises();
    expect(vi.mocked(api)).toHaveBeenCalledTimes(2);
    expect(vi.mocked(api).mock.calls[1][0]).toBe("/app/hosts?q=Rou");
    expect(wrapper.find('[role="alert"]').exists()).toBe(false);
    expect(wrapper.text()).toContain("Marc Roux");
  });

  it("garde la liste vide SANS alerte quand le serveur répond qu'aucun hôte ne correspond", async () => {
    vi.useFakeTimers();
    vi.mocked(api).mockResolvedValueOnce({ hosts: [] } as never);
    const wrapper = mount(VisitHostPicker, {
      props: { inputId: "host" },
      global: { plugins: [createAppI18n("fr")] },
    });
    await typeQuery(wrapper, "Zzz");
    expect(wrapper.find('[role="alert"]').exists()).toBe(false);
  });

  it("parle allemand et anglais", async () => {
    for (const [locale, text, button] of [
      ["de", "Antwort nicht erhalten", "Erneut versuchen"],
      ["en", "Response not received", "Try again"],
    ]) {
      vi.useFakeTimers();
      vi.mocked(api).mockRejectedValueOnce(new NetworkError("Failed to fetch"));
      const wrapper = mount(VisitHostPicker, {
        props: { inputId: "host" },
        global: { plugins: [createAppI18n(locale)] },
      });
      await typeQuery(wrapper, "Rou");
      expect(wrapper.find('[role="alert"]').text()).toContain(text);
      expect(wrapper.findAll("button").some((b) => b.text() === button)).toBe(true);
      wrapper.unmount();
      vi.useRealTimers();
    }
  });
});
