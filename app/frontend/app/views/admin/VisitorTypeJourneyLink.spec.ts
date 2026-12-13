// Exigences couvertes : ADM-04, ADM-14, V2-14 (E6, Axionyx 21h07) : le parcours d'un type ne se règle plus sur sa fiche
// mais dans l'onglet « Parcours » du Studio de la tablette. La fiche ne montre plus ni cases, ni flèches, ni règles, et
// renvoie vers le Studio ; l'enregistrement de la fiche n'envoie plus flow / flow_rules (sinon il écraserait le
// brouillon du parcours par la passerelle serveur, E-M1 a).
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import VisitorTypeEdit from "./VisitorTypeEdit.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { testRouter } from "@/test/router";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const type = {
  public_id: "t1",
  key: "visitor",
  name: "Visiteur",
  name_i18n: { fr: "Visiteur" },
  flow: ["identity", "host", "form", "summary"],
  flow_rules: [{ skip: "photo", field: "f", equals: true }],
  label_fields: ["tenant", "name", "date"],
  send_wifi: false,
  send_policy: false,
  group_visit: false,
  access_profile: null,
  print_label: false,
  announce_default: false,
  position: 1,
  fields_count: 0,
};

async function mounted() {
  vi.mocked(api).mockImplementation(async (path: string) => {
    if (path === "/app/admin/visitor_types/t1")
      return { visitor_type: type, screens: ["identity", "host", "form", "summary"] } as never;
    if (path === "/app/admin/sites") return { sites: [] } as never;
    if (path === "/app/admin/visitor_types") return { visitor_types: [type] } as never;
    return { fields: [], form_fields: [] } as never;
  });
  const wrapper = mount(VisitorTypeEdit, {
    props: { id: "t1" },
    global: {
      plugins: [testRouter(), createAppI18n("fr")],
      stubs: {
        TranslationsField: true,
        RouterLink: { props: ["to"], template: '<a :href="to"><slot /></a>' },
      },
    },
  });
  await flushPromises();
  return wrapper;
}

describe("Fiche du type : le parcours se règle dans le Studio (V2-14, E6)", () => {
  it("ne montre plus le bloc Parcours ni les règles, et renvoie vers l'onglet Parcours du Studio", async () => {
    const wrapper = await mounted();
    expect(wrapper.find("[data-testid=flow]").exists()).toBe(false);
    expect(wrapper.find("[data-testid=flow-screens]").exists()).toBe(false);
    expect(wrapper.find("[data-testid=flow-rules]").exists()).toBe(false);
    const link = wrapper.find("[data-testid=journey-studio-link] a");
    expect(link.attributes("href")).toBe("/admin/studio?tab=journeys&type=t1");
    expect(link.text()).toBe("Modifier le parcours dans le Studio de la tablette");
  });

  it("n'envoie plus flow ni flow_rules en enregistrant la fiche", async () => {
    const wrapper = await mounted();
    vi.mocked(api).mockClear();
    vi.mocked(api).mockResolvedValue({ visitor_type: type } as never);
    await wrapper.find("form").trigger("submit");
    await flushPromises();
    const call = vi
      .mocked(api)
      .mock.calls.find(([, init]) => (init as RequestInit | undefined)?.method === "PATCH");
    const sent = JSON.parse(String((call![1] as RequestInit).body)).visitor_type;
    expect(sent).not.toHaveProperty("flow");
    expect(sent).not.toHaveProperty("flow_rules");
    expect(sent.name_i18n).toEqual({ fr: "Visiteur" });
  });
});
