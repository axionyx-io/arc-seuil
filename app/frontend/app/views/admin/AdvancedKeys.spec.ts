// Exigences couvertes : ADM-03, ADM-04, ADM-05, ADM-09, ADM-16, VIS-13, VIS-14, CDC §7.5 (« rien de technique au premier
// plan »). (ordre d'Axionyx du 28/11, lot C ; relecture du PDF P26, P28) : identifiants techniques
// encore au premier plan des fiches d'administration (« plan_audit » du document demandé, clés de point de
// rassemblement et d'entrée « Identifiant technique… », clé d'un type, d'un champ, d'un rôle). Chaque identifiant est
// proposé d'après le nom (ou tiré au hasard pour une entrée) et replié sous « Avancé », jamais au premier plan.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount, type VueWrapper } from "@vue/test-utils";
import { createPinia, setActivePinia } from "pinia";
import SiteEdit from "./SiteEdit.vue";
import VisitorTypeEdit from "./VisitorTypeEdit.vue";
import VisitorTypes from "./VisitorTypes.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));
vi.mock("vue-router", async (importOriginal) => ({
  ...(await importOriginal<object>()),
  useRouter: () => ({ push: vi.fn() }),
}));

// L'identifiant est dans un repli « Avancé » fermé : présent dans le formulaire (valeur envoyée), jamais affiché.
function expectFolded(wrapper: VueWrapper<unknown>, input: string, value?: string) {
  const field = wrapper.get<HTMLInputElement>(input).element;
  const details = field.closest("details");
  expect(details, `${input} replié`).not.toBeNull();
  expect(details!.open, `${input} fermé`).toBe(false);
  expect(details!.querySelector("summary")?.textContent?.trim()).toBe("Avancé : identifiant interne");
  if (value !== undefined) expect(field.value).toBe(value);
  // Hors des replis, aucun texte « Identifiant technique » ni « Identifiant interne ».
  const outside = [...wrapper.element.querySelectorAll("label")].filter((l) => !l.closest("details"));
  expect(outside.map((l) => l.textContent).join(" ")).not.toMatch(/Identifiant (technique|interne)/);
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Identifiants techniques repliés sous « Avancé »", () => {
  it("fiche du site : clé du point de rassemblement et de l'entrée", async () => {
    setActivePinia(createPinia());
    vi.mocked(api).mockResolvedValue({} as never);
    const wrapper = mount(SiteEdit, {
      props: { id: "new" },
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")], stubs: { HostPicker: true, KioskThemePreview: true } },
    });
    await flushPromises();
    for (const text of ["Ajouter un point de rassemblement", "Ajouter une entrée"])
      await wrapper
        .findAll("button")
        .find((b) => b.text() === text)!
        .trigger("click");
    expectFolded(wrapper, "#assembly-point-key-0", "point-1");
    expectFolded(wrapper, "#entrance-key-0");
    expect(wrapper.get<HTMLInputElement>("#entrance-key-0").element.value).toMatch(/^entree-/);
  });

  it("types de visiteurs : clé du nouveau type proposée d'après le nom", async () => {
    vi.mocked(api).mockResolvedValue({ visitor_types: [] } as never);
    const wrapper = mount(VisitorTypes, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")], stubs: { RouterLink: true } },
    });
    await flushPromises();
    await wrapper.get("#type-name").setValue("Auditeur ISO");
    expectFolded(wrapper, "#type-key", "auditeur_iso");
  });

  it("fiche du type : clé du nouveau champ et du document demandé (« plan_audit »)", async () => {
    const type = {
      public_id: "t1",
      key: "auditor",
      name: "Auditeur ISO",
      name_i18n: { fr: "Auditeur ISO" },
      flow: ["identity", "summary"],
      label_fields: [],
      document_requests: [],
      position: 1,
      fields_count: 0,
    };
    vi.mocked(api).mockImplementation(async (path: string) => {
      if (path === "/app/admin/visitor_types/t1")
        return { visitor_type: type, screens: ["identity", "summary"] } as never;
      if (path === "/app/admin/sites") return { sites: [] } as never;
      if (path === "/app/admin/visitor_types") return { visitor_types: [type] } as never;
      return { fields: [], form_fields: [] } as never;
    });
    const wrapper = mount(VisitorTypeEdit, {
      props: { id: "t1" },
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")], stubs: { RouterLink: true } },
    });
    await flushPromises();
    await wrapper.get("#field-label-fr").setValue("Numéro de badge");
    expectFolded(wrapper, "#field-key", "numero_de_badge");
    await wrapper
      .findAll("button")
      .find((b) => b.text() === "Demander un document")!
      .trigger("click");
    await wrapper.get("[data-testid='pre-visit'] input[lang='fr']").setValue("Plan d'audit");
    expectFolded(wrapper, "#doc-key-0", "plan_d_audit");
  });

  it("un identifiant invalide ouvre son repli pour que le navigateur montre le champ", async () => {
    vi.mocked(api).mockResolvedValue({ visitor_types: [] } as never);
    const wrapper = mount(VisitorTypes, {
      attachTo: document.body,
      global: { plugins: [createAppI18n("fr")], stubs: { RouterLink: true } },
    });
    await flushPromises();
    const key = wrapper.get<HTMLInputElement>("#type-key").element;
    key.dispatchEvent(new Event("invalid"));
    expect(key.closest("details")!.open).toBe(true);
  });
});

// Garde statique : aucun champ de clé (`.key`, `newKey`) n'est saisi hors du composant AdvancedKey dans les fiches.
const sources = import.meta.glob<string>("./*.vue", { query: "?raw", import: "default", eager: true });
describe("garde : clés saisies seulement par AdvancedKey", () => {
  it("aucun <input v-model=…key> direct dans les fiches d'administration", () => {
    const offenders = Object.entries(sources)
      .filter(([, source]) => /<input[^>]*v-model="[\w.]*(?:\.key|newKey)"/.test(source))
      .map(([path]) => path);
    expect(offenders).toEqual([]);
  });
});
