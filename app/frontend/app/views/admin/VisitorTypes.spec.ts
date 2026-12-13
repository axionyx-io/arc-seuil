// Exigences couvertes : ADM-04, V2-14 : la liste des types montre le parcours servi à la
// tablette, tiré de journey_summary ; le serveur ne rend plus flow ni flow_rules, et la liste doit s'afficher sans eux.
import { describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import VisitorTypes from "./VisitorTypes.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";
import { testRouter } from "@/test/router";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

describe("Liste des types de visiteurs", () => {
  it("affiche les huit écrans possibles du parcours, dans l'ordre servi", async () => {
    const journey_summary = ["identity", "host", "form", "policy", "tasks", "safety", "photo", "summary"];
    vi.mocked(api).mockResolvedValue({
      visitor_types: [
        { public_id: "t1", name: "Intervenant", journey_summary, branches: 1, fields_count: 4 },
      ],
    } as never);
    const wrapper = mount(VisitorTypes, {
      global: {
        plugins: [testRouter(), createAppI18n("fr")],
        stubs: { RouterLink: { props: ["to"], template: '<a :href="to"><slot /></a>' } },
      },
    });
    await flushPromises();
    const cells = wrapper.findAll("[data-testid=visitor-types] tbody td").map((cell) => cell.text());
    expect(cells).toEqual([
      "Intervenant",
      "Identité → Hôte → Formulaire → Règlement à signer → Points de sécurité à confirmer → " +
        "Consignes ou vidéo de sécurité → Photo → Récapitulatif",
      "4",
    ]);
  });
});
