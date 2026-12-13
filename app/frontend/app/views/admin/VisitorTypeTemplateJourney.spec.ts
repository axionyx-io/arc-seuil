// Exigences couvertes : ADM-15, V2-14 (revue E6-M1, décision Axionyx 23h03 point 3) : appliquer un modèle à un type dont
// le parcours est en cours d'édition dans le Studio REMPLACE ce brouillon ; la fiche le dit avant (étapes avant et
// après) et demande confirmation. « Annuler » ne fait rien ; « Remplacer » renvoie avec confirm_journey_replace=true.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import VisitorTypeEdit from "./VisitorTypeEdit.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { testRouter } from "@/test/router";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const row = (public_id: string, name: string) => ({
  public_id,
  key: public_id,
  name,
  name_i18n: { fr: name },
  label_fields: [],
  send_wifi: false,
  send_policy: false,
  group_visit: false,
  access_profile: null,
  print_label: false,
  announce_default: false,
  position: 1,
  fields_count: 0,
});
const changes = {
  settings: [],
  fields: { added: [], updated: [] },
  kept_fields: [],
  kind_conflicts: [],
  safety_video: false,
  journey: {
    replaces_draft: true,
    before: ["identity", "host", "photo", "summary"],
    after: ["identity", "host", "summary"],
  },
};

async function mounted(journey = changes.journey) {
  vi.mocked(api).mockReset();
  vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
    if (path === "/app/admin/visitor_types/t1") return { visitor_type: row("t1", "Visiteur") } as never;
    if (path === "/app/admin/sites") return { sites: [] } as never;
    if (path === "/app/admin/visitor_types")
      return { visitor_types: [row("t1", "Visiteur"), row("t2", "Livreur")] } as never;
    if (path === "/app/admin/visitor_types/t1/apply_template") {
      const body = JSON.parse(String(init?.body));
      return { changes: { ...changes, journey }, applied: body.apply === true } as never;
    }
    return { fields: [], form_fields: [] } as never;
  });
  const wrapper = mount(VisitorTypeEdit, {
    props: { id: "t1" },
    attachTo: document.body,
    global: {
      plugins: [testRouter(), createAppI18n("fr")],
      stubs: {
        TranslationsField: true,
        RouterLink: { props: ["to"], template: '<a :href="to"><slot /></a>' },
      },
    },
  });
  await flushPromises();
  await wrapper.find("[data-testid=apply-template]").trigger("submit");
  await flushPromises();
  return wrapper;
}
const applyCalls = () =>
  vi
    .mocked(api)
    .mock.calls.filter(([path]) => path === "/app/admin/visitor_types/t1/apply_template")
    .map(([, init]) => JSON.parse(String((init as RequestInit).body)));

describe("Appliquer un modèle sur un parcours en cours d'édition", () => {
  it("l'aperçu annonce le remplacement ; la confirmation dit avant / après ; Annuler ne fait rien", async () => {
    const wrapper = await mounted();
    expect(wrapper.find("[data-testid=template-changes]").text()).toContain(
      "Le parcours en cours d'édition dans le Studio sera remplacé",
    );
    await wrapper.find("[data-testid=template-apply]").trigger("click");
    const panel = wrapper.find("[data-testid=journey-replace-confirm]");
    expect(panel.exists()).toBe(true);
    expect(panel.find("[data-testid=journey-replace-before]").text()).toBe(
      "Identité › Hôte › Photo › Récapitulatif",
    );
    expect(panel.find("[data-testid=journey-replace-after]").text()).toBe("Identité › Hôte › Récapitulatif");
    expect(applyCalls()).toEqual([{ template: "t2", apply: false }]);
    await panel.find("[data-testid=journey-replace-cancel]").trigger("click");
    await flushPromises();
    expect(wrapper.find("[data-testid=journey-replace-confirm]").exists()).toBe(false);
    expect(applyCalls()).toEqual([{ template: "t2", apply: false }]);
    wrapper.unmount();
  });

  // Brouillon sans travail en cours : le changement de parcours reste annoncé, sans confirmation de remplacement.
  it("un parcours différent est annoncé même quand rien n'est remplacé ; identique, il ne l'est pas", async () => {
    const steps = ["identity", "host", "summary"];
    const changed = await mounted({
      replaces_draft: false,
      before: steps,
      after: ["identity", "host", "tasks", "summary"],
    });
    const announced = changed.find("[data-testid=template-changes]").text();
    expect(announced).toContain("Parcours (écrans et ordre)");
    expect(announced).not.toContain("sera remplacé");
    await changed.find("[data-testid=template-apply]").trigger("click");
    await flushPromises();
    expect(changed.find("[data-testid=journey-replace-confirm]").exists()).toBe(false);
    expect(applyCalls().at(-1)).toEqual({ template: "t2", apply: true });
    changed.unmount();

    const same = await mounted({ replaces_draft: false, before: steps, after: steps });
    expect(same.text()).not.toContain("Parcours (écrans et ordre)");
    same.unmount();
  });

  it("Remplacer renvoie l'application avec confirm_journey_replace=true", async () => {
    const wrapper = await mounted();
    await wrapper.find("[data-testid=template-apply]").trigger("click");
    await wrapper.find("[data-testid=journey-replace-ok]").trigger("click");
    await flushPromises();
    expect(applyCalls().at(-1)).toEqual({ template: "t2", apply: true, confirm_journey_replace: true });
    expect(wrapper.find("[data-testid=journey-replace-confirm]").exists()).toBe(false);
    wrapper.unmount();
  });

  // Décision Axionyx 23h37 : Échap ANNULE partout, jamais ne valide (défaut WebKit/Firefox de dialog.returnValue).
  it("Échap sur la confirmation la ferme et n'appelle aucune API", async () => {
    const wrapper = await mounted();
    await wrapper.find("[data-testid=template-apply]").trigger("click");
    const callsBefore = vi.mocked(api).mock.calls.length;
    await wrapper.find("[data-testid=journey-replace-confirm]").trigger("keydown", { key: "Escape" });
    await flushPromises();
    expect(wrapper.find("[data-testid=journey-replace-confirm]").exists()).toBe(false);
    expect(vi.mocked(api).mock.calls.length).toBe(callsBefore);
    expect(applyCalls()).toEqual([{ template: "t2", apply: false }]);
    wrapper.unmount();
  });

  it("un clic à l'extérieur de la confirmation n'appelle aucune API", async () => {
    const wrapper = await mounted();
    await wrapper.find("[data-testid=template-apply]").trigger("click");
    const callsBefore = vi.mocked(api).mock.calls.length;
    document.body.dispatchEvent(new MouseEvent("pointerdown", { bubbles: true }));
    document.body.dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    document.body.click();
    await wrapper.find("legend").trigger("click");
    await flushPromises();
    expect(vi.mocked(api).mock.calls.length).toBe(callsBefore);
    expect(applyCalls()).toEqual([{ template: "t2", apply: false }]);
    wrapper.unmount();
  });
});
