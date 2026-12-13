// Exigences couvertes : REC-01, VIS-08 (refonte visuelle 27/11, point 21) : une visite attendue dont l'heure est
// passée (indicateur « late » calculé par le serveur, à son heure) se lit « En retard » avec sa propre icône, jamais la
// couleur seule ; « Attendue » reste pour une visite à l'heure.
import { describe, expect, it } from "vitest";
import { mount } from "@vue/test-utils";
import StatusBadge from "./StatusBadge.vue";
import { createAppI18n } from "@/lib/i18n";

const badge = (props: Record<string, unknown>, locale = "fr") =>
  mount(StatusBadge, { props: props as never, global: { plugins: [createAppI18n(locale)] } });

describe("StatusBadge : en retard (REC-01)", () => {
  it("dit « En retard » pour une visite attendue marquée late, avec un état distinct", () => {
    const wrapper = badge({ status: "expected", late: true });
    expect(wrapper.text()).toBe("En retard");
    expect(wrapper.attributes("data-status")).toBe("late");
    expect(wrapper.find("svg").exists()).toBe(true);
  });

  it("garde « Attendue » à l'heure, et ignore late pour une visite arrivée", () => {
    expect(badge({ status: "expected", late: false }).text()).toBe("Attendue");
    expect(badge({ status: "arrived", late: true }).text()).toBe("Arrivée");
  });

  it("traduit « En retard » en allemand et en anglais", () => {
    expect(badge({ status: "expected", late: true }, "de").text()).toBe("Verspätet");
    expect(badge({ status: "expected", late: true }, "en").text()).toBe("Late");
  });
});
