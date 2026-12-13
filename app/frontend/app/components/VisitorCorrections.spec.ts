// Exigences couvertes : VIS-10, V2-2 ; point 2 de la fiche V2 (plan rév. 4, §5) : bandeau « Corrections du visiteur (n) »
// en haut du carnet, panneau avant → après, « Appliquer à la fiche » et « Ignorer » ; un nouvel e-mail est signalé avant
// d'appliquer (refus = rien d'envoyé) ; un refus du serveur affiche son message ; sans proposition, aucun bandeau.
// Revue N1 : une ligne non applicable le dit avec sa raison, sans avertissement e-mail ; sans ligne applicable,
// pas d'« Appliquer » ; le message final nomme les champs réellement écrits.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import VisitorCorrections from "./VisitorCorrections.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const row = (id: string, changes: object[]) => ({
  public_id: id,
  created_at: "2026-12-12T10:00:00+01:00",
  visitor: { public_id: `v-${id}`, name: "Camille Exempla" },
  changes,
});

async function mountWith(corrections: object[]) {
  vi.mocked(api).mockResolvedValueOnce({ corrections } as never);
  const wrapper = mount(VisitorCorrections, {
    attachTo: document.body,
    global: { plugins: [createAppI18n("fr")] },
  });
  await flushPromises();
  return wrapper;
}

describe("Carnet : corrections du visiteur (point 2)", () => {
  afterEach(() => {
    vi.mocked(api).mockReset();
    vi.restoreAllMocks();
  });

  it("sans proposition : aucun bandeau", async () => {
    const wrapper = await mountWith([]);
    expect(wrapper.find("[data-testid='visitor-corrections-banner']").exists()).toBe(false);
    wrapper.unmount();
  });

  it("bandeau, panneau avant → après, Appliquer puis plus rien en attente", async () => {
    const wrapper = await mountWith([
      row("c1", [
        { key: "company", before: "Exempla Conseil", after: "Globex SA", applicable: true, reason: null },
        { key: "salutation", before: null, after: "mr", applicable: true, reason: null },
      ]),
    ]);
    expect(wrapper.get("[data-testid='visitor-corrections-banner']").text()).toBe(
      "Corrections du visiteur (1)",
    );
    await wrapper.get("[data-testid='visitor-corrections-banner'] button").trigger("click");
    const panel = wrapper.get("[data-testid='visitor-corrections']");
    expect(panel.get("[data-field='company']").text()).toContain("Exempla Conseil → Globex SA");
    expect(panel.get("[data-field='salutation']").text()).toContain("(vide) → Monsieur");
    vi.mocked(api).mockResolvedValueOnce({ duplicate: null, fields: ["company", "salutation"] } as never);
    await panel.get("[data-testid='visitor-correction-apply']").trigger("click");
    await flushPromises();
    expect(vi.mocked(api)).toHaveBeenLastCalledWith("/app/visitor_corrections/c1/apply", { method: "POST" });
    expect(wrapper.emitted("applied")).toHaveLength(1);
    expect(wrapper.find("[data-testid='visitor-corrections-banner']").exists()).toBe(false);
    expect(wrapper.get("[data-testid='visitor-corrections-message']").text()).toBe(
      "Fiche mise à jour : Entreprise, Civilité.",
    );
    wrapper.unmount();
  });

  it("nouvel e-mail : avertissement avant d'appliquer ; refusé, rien n'est envoyé", async () => {
    const wrapper = await mountWith([
      row("c2", [
        { key: "email", before: "a@exemple.ch", after: "b@exemple.ch", applicable: true, reason: null },
      ]),
    ]);
    await wrapper.get("[data-testid='visitor-corrections-banner'] button").trigger("click");
    const confirm = vi.spyOn(window, "confirm").mockReturnValue(false);
    await wrapper.get("[data-testid='visitor-correction-apply']").trigger("click");
    expect(confirm).toHaveBeenCalledOnce();
    expect(vi.mocked(api)).toHaveBeenCalledTimes(1); // seulement le chargement de la liste
    wrapper.unmount();
  });

  it("ligne non applicable : raison dite, pas d'avertissement e-mail ; message = champs écrits seulement", async () => {
    const wrapper = await mountWith([
      row("c5", [
        {
          key: "email",
          before: "a@exemple.ch",
          after: "b@exemple.ch",
          applicable: false,
          reason: "other_record",
        },
        { key: "company", before: "A", after: "B", applicable: true, reason: null },
      ]),
    ]);
    await wrapper.get("[data-testid='visitor-corrections-banner'] button").trigger("click");
    const email = wrapper.get("[data-field='email']");
    expect(email.attributes("data-applicable")).toBe("no");
    expect(email.get("[data-testid='visitor-correction-not-applicable']").text()).toBe(
      "(données d'une autre fiche : ne sera pas appliqué)",
    );
    expect(
      wrapper.find("[data-field='company'] [data-testid='visitor-correction-not-applicable']").exists(),
    ).toBe(false);
    const confirm = vi.spyOn(window, "confirm");
    vi.mocked(api).mockResolvedValueOnce({ duplicate: null, fields: ["company"] } as never);
    await wrapper.get("[data-testid='visitor-correction-apply']").trigger("click");
    await flushPromises();
    expect(confirm).not.toHaveBeenCalled();
    expect(wrapper.get("[data-testid='visitor-corrections-message']").text()).toBe(
      "Fiche mise à jour : Entreprise.",
    );
    wrapper.unmount();
  });

  it("aucune ligne applicable : pas d'« Appliquer », seul « Ignorer »", async () => {
    const wrapper = await mountWith([
      row("c6", [
        {
          key: "phone",
          before: "•••• 53",
          after: "•••• 99",
          masked: true,
          applicable: false,
          reason: "phone_not_allowed",
        },
      ]),
    ]);
    await wrapper.get("[data-testid='visitor-corrections-banner'] button").trigger("click");
    expect(wrapper.find("[data-testid='visitor-correction-apply']").exists()).toBe(false);
    expect(wrapper.find("[data-testid='visitor-correction-ignore']").exists()).toBe(true);
    expect(wrapper.get("[data-testid='visitor-correction-not-applicable']").text()).toContain(
      "ne sera pas appliqué",
    );
    wrapper.unmount();
  });

  it("Ignorer ; un refus du serveur montre son message et garde la proposition", async () => {
    const wrapper = await mountWith([
      row("c3", [{ key: "company", before: "A", after: "B", applicable: true, reason: null }]),
      row("c4", [
        { key: "last_name", before: "Exempla", after: "Exempla-Martin", applicable: true, reason: null },
      ]),
    ]);
    await wrapper.get("[data-testid='visitor-corrections-banner'] button").trigger("click");
    vi.mocked(api).mockResolvedValueOnce(undefined as never);
    await wrapper.findAll("[data-testid='visitor-correction-ignore']")[0].trigger("click");
    await flushPromises();
    expect(vi.mocked(api)).toHaveBeenLastCalledWith("/app/visitor_corrections/c3/ignore", { method: "POST" });
    expect(wrapper.findAll("[data-testid='visitor-correction']")).toHaveLength(1);
    vi.mocked(api).mockRejectedValueOnce(
      Object.assign(new Error("409"), { payload: { message: "Arrivée en cours." } }),
    );
    await wrapper.get("[data-testid='visitor-correction-apply']").trigger("click");
    await flushPromises();
    expect(wrapper.get("[data-testid='visitor-corrections-error']").text()).toBe("Arrivée en cours.");
    expect(wrapper.findAll("[data-testid='visitor-correction']")).toHaveLength(1);
    wrapper.unmount();
  });
});
