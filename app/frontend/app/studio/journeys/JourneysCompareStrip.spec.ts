// Exigences couvertes : V2-14, V2-18 — bandeau « Comparer » : pour le visiteur suivi, étapes ajoutées et retirées
// entre chemin publié et brouillon ; ◀ ▶ font avancer les deux tablettes ensemble (écran montré).
import { describe, expect, it } from "vitest";
import { mount } from "@vue/test-utils";
import { createAppI18n } from "@/lib/i18n";
import { legacyJourney } from "@/lib/journey";
import JourneysCompareStrip from "./JourneysCompareStrip.vue";

describe("bandeau Comparer", () => {
  it("marque les différences et fait avancer les tablettes", async () => {
    const wrapper = mount(JourneysCompareStrip, {
      props: {
        published: legacyJourney(["identity", "host", "policy", "summary"], []),
        draft: legacyJourney(["identity", "host", "photo", "summary"], []),
        persona: { answers: {}, facts: {} },
      },
      global: { plugins: [createAppI18n("fr")] },
    });
    const marks = wrapper.findAll("li").map((li) => [li.text(), li.attributes("data-mark")]);
    expect(marks).toEqual([
      ["Identité", "same"],
      ["Hôte", "same"],
      ["Photo ajoutée", "added"],
      ["Document à signer retirée", "removed"],
      ["Récapitulatif", "same"],
    ]);
    expect(wrapper.find("[data-testid=journey-compare-prev]").attributes("disabled")).toBeDefined();
    await wrapper.find("[data-testid=journey-compare-next]").trigger("click");
    await wrapper.find("[data-testid=journey-compare-next]").trigger("click");
    await wrapper.find("[data-testid=journey-compare-prev]").trigger("click");
    expect(wrapper.emitted("show")).toEqual([["host"], ["photo"], ["host"]]);
  });
});
