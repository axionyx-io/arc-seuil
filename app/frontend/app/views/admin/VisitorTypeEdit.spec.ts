// Exigences couvertes : ADM-14, REC-10 (refonte visuelle 27/11, point 21 « zéro plantage », constat du robot
// de parcours) : « Monter » sur le premier écran du parcours (et « Descendre » sur le
// dernier, idem pour l'étiquette) restait actif sans rien faire ; dans le parcours, identité et récapitulatif sont fixes,
// donc « Monter » sous l'identité et « Descendre » au-dessus du récapitulatif ne font rien non plus (2e passage du robot).
// Tout déplacement impossible a son bouton désactivé. Depuis la V2-14 (E6), le parcours se règle dans le Studio :
// seule la liste de l'étiquette garde ses flèches sur cette fiche (VisitorTypeJourneyLink.spec.ts).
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

describe("Type de visiteur : flèches aux extrémités (ADM-14, REC-10)", () => {
  it("désactive « Monter » en tête et « Descendre » en fin, pour l'étiquette", async () => {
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
        stubs: { TranslationsField: true, RouterLink: true },
      },
    });
    await flushPromises();
    // [Monter actif, Descendre actif] par ligne.
    const expected: Record<string, [boolean, boolean][]> = {
      "[data-testid=label-fields]": [
        [false, true],
        [true, true],
        [true, false],
      ],
    };
    for (const [list, rows] of Object.entries(expected)) {
      const items = wrapper.findAll(`${list} li`);
      expect(items.length, list).toBe(rows.length);
      rows.forEach(([up, down], i) => {
        const enabled = (label: string) =>
          items[i].find(`button[aria-label='${label}']`).attributes("disabled") === undefined;
        expect(enabled("Monter"), `${list} ${i} monter`).toBe(up);
        expect(enabled("Descendre"), `${list} ${i} descendre`).toBe(down);
      });
    }
  });
});

// V2-14 : le nom et l'ordre attendent « Publier », les champs non : l'écran le dit.
describe("Type de visiteur : champs appliqués tout de suite", () => {
  it("dit sous les champs qu'ils s'appliquent tout de suite sur la tablette", async () => {
    vi.mocked(api).mockImplementation(async (path: string) => {
      if (path === "/app/admin/visitor_types/t1") return { visitor_type: type, screens: [] } as never;
      if (path === "/app/admin/sites") return { sites: [] } as never;
      if (path === "/app/admin/visitor_types") return { visitor_types: [type] } as never;
      return { fields: [], form_fields: [] } as never;
    });
    const wrapper = mount(VisitorTypeEdit, {
      props: { id: "t1" },
      global: {
        plugins: [testRouter(), createAppI18n("fr")],
        stubs: { TranslationsField: true, RouterLink: true },
      },
    });
    await flushPromises();
    expect(wrapper.find("[data-testid=fields-live]").text()).toBe(
      "Une modification des champs s'applique tout de suite sur la tablette, sans « Publier ».",
    );
  });
});
