// Exigences couvertes : ADM-05, KIO-02. (ordre d'Axionyx du 28/11, lot C) : libellé d'un champ
// existant modifiable ; pour une liste, les libellés des valeurs gardent leur nombre et leur ordre (les valeurs
// enregistrées ne changent pas, les réponses déjà saisies restent lisibles).
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import VisitorTypeEdit from "./VisitorTypeEdit.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { testRouter } from "@/test/router";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const type = {
  public_id: "t1",
  key: "contractor",
  name: "Intervenant",
  name_i18n: { fr: "Intervenant" },
  flow: ["identity", "form", "summary"],
  label_fields: [],
  document_requests: [],
  position: 1,
  fields_count: 1,
};
const vehicle = {
  key: "vehicle",
  kind: "list",
  requirement: "optional",
  position: 1,
  standard: false,
  label_i18n: { fr: "Véhicule" },
  options: [
    { value: "car", label_i18n: { fr: "Voiture" } },
    { value: "van", label_i18n: { fr: "Camionnette" } },
  ],
};

async function mountEdit() {
  vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
    if (init?.method === "PATCH") {
      const body = JSON.parse(String(init.body)).form_field;
      return { form_field: { ...vehicle, ...body } } as never;
    }
    if (path === "/app/admin/visitor_types/t1")
      return {
        visitor_type: { ...type, form_fields: [vehicle] },
        screens: ["identity", "form", "summary"],
      } as never;
    if (path === "/app/admin/sites") return { sites: [] } as never;
    if (path === "/app/admin/visitor_types") return { visitor_types: [type] } as never;
    return { fields: [vehicle], form_fields: [vehicle] } as never;
  });
  const wrapper = mount(VisitorTypeEdit, {
    props: { id: "t1" },
    attachTo: document.body,
    global: { plugins: [testRouter(), createAppI18n("fr")], stubs: { RouterLink: true } },
  });
  await flushPromises();
  return wrapper;
}
afterEach(() => {
  document.body.innerHTML = "";
});

describe("Libellé d'un champ existant", () => {
  it("envoie les libellés FR/DE/EN et ceux des valeurs, sans toucher aux valeurs", async () => {
    const wrapper = await mountEdit();
    const row = wrapper.find("[data-field='vehicle']");
    expect(row.exists()).toBe(true);
    await row
      .findAll("button")
      .find((b) => b.text() === "Modifier le libellé")!
      .trigger("click");
    await wrapper.get("#edit-field-label-de").setValue("Fahrzeug");
    await wrapper.get("#edit-field-options-de").setValue("Auto, Lieferwagen");
    await wrapper.get("[data-testid='field-label-edit'] form").trigger("submit");
    await flushPromises();
    const patch = vi.mocked(api).mock.calls.find(([, init]) => init?.method === "PATCH")!;
    expect(patch[0]).toBe("/app/admin/visitor_types/t1/form_fields/vehicle");
    expect(JSON.parse(String(patch[1]!.body)).form_field).toEqual({
      label_i18n: { fr: "Véhicule", de: "Fahrzeug" },
      options: [
        { value: "car", label_i18n: { fr: "Voiture", de: "Auto" } },
        { value: "van", label_i18n: { fr: "Camionnette", de: "Lieferwagen" } },
      ],
    });
    expect(wrapper.find("[data-testid='field-label-edit']").exists()).toBe(false);
  });

  it("refuse une liste dont le nombre de valeurs change, sans rien envoyer", async () => {
    const wrapper = await mountEdit();
    await wrapper
      .find("[data-field='vehicle']")
      .findAll("button")
      .find((b) => b.text() === "Modifier le libellé")!
      .trigger("click");
    await wrapper.get("#edit-field-options-en").setValue("Car");
    await wrapper.get("[data-testid='field-label-edit'] form").trigger("submit");
    await flushPromises();
    expect(vi.mocked(api).mock.calls.some(([, init]) => init?.method === "PATCH")).toBe(false);
    expect(wrapper.get("[data-testid='field-label-edit'] [role='alert']").text()).toContain("2 valeurs");
  });
});
