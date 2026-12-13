// Exigences couvertes : ADM-04, ADM-14, V2-14 — onglet « Parcours » du Studio : ajouter une étape (clavier, glisser),
// créer un aiguillage (deux chemins), refus de retirer une étape obligatoire, annuler/rétablir, visiteur suivi = chemin
// de pathFor, brouillon poussé au jumeau à chaque changement, refus du serveur (422) dit en phrases sans perte du
// brouillon, aucun attribut style (CSP), contrôles ≥ 44 px, bandeau « Comparer » dans la barre de plein écran.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount, type VueWrapper } from "@vue/test-utils";
import { defineComponent, h, ref } from "vue";
import { createAppI18n } from "@/lib/i18n";
import { legacyJourney, pathFor, stepsFor, type JourneyDocument } from "@/lib/journey";
import JourneysTab from "./JourneysTab.vue";
import * as journeysApi from "./api";
import { ApiError } from "@/lib/api";
import { readFileSync } from "node:fs";

vi.mock("./api", async (importOriginal) => ({
  ...(await importOriginal<object>()),
  listJourneys: vi.fn(),
  saveDraft: vi.fn(),
  validateJourney: vi.fn(),
  getVersion: vi.fn(),
  listVersions: vi.fn(),
  restoreVersion: vi.fn(),
}));

const draft = legacyJourney(["identity", "host", "form", "policy", "summary"], []);
const oldDoc = legacyJourney(["identity", "host", "photo", "summary"], []);
const versionV2 = { id: "v2", number: 2, sha256: "b", frozen_at: "2026-12-01T09:00:00Z" };
const row = {
  public_id: "contractor",
  key: "contractor",
  name_i18n: { fr: "Intervenant", de: "Handwerker", en: "Contractor" },
  fields: [{ key: "heights", kind: "boolean", label_i18n: { fr: "Travaux en hauteur ?" }, options: [] }],
  draft: { document: draft, sha256: "x", updated_at: "2026-12-02T10:00:00Z" },
  latest_version: null,
  published_version: null,
};

// jsdom n'a ni PointerEvent ni elementFromPoint : équivalents minimes pour simuler un glisser.
if (typeof window.PointerEvent === "undefined") {
  class PointerEventShim extends MouseEvent {
    pointerType: string;
    constructor(type: string, init: PointerEventInit = {}) {
      super(type, init);
      this.pointerType = init.pointerType ?? "mouse";
    }
  }
  (window as unknown as { PointerEvent: unknown }).PointerEvent = PointerEventShim;
}
if (!document.elementFromPoint) document.elementFromPoint = () => null;

let wrapper: VueWrapper;
const twin = { push: vi.fn(), show: vi.fn(), play: vi.fn() };

async function mounted(props: Record<string, unknown> = {}) {
  wrapper = mount(JourneysTab, {
    props: { site: "s1", twin, ...props },
    attachTo: document.body,
    global: { plugins: [createAppI18n("fr")] },
  });
  await flushPromises();
  return wrapper;
}
const stations = () =>
  wrapper.findAll("[role=treeitem]:not(.journeys-lane)").map((el) => el.attributes("data-id"));
const live = () => wrapper.find("[data-testid=journey-live]").text();
const station = (id: string) => wrapper.find(`[role=treeitem][data-id="${id}"]`);
const tile = (step: string) => wrapper.find(`[data-testid=journey-palette] [data-step="${step}"]`);

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
  vi.mocked(journeysApi.listJourneys).mockResolvedValue({
    steps: [],
    facts: [],
    visitor_types: [JSON.parse(JSON.stringify(row))],
  });
  vi.mocked(journeysApi.validateJourney).mockResolvedValue([]);
  vi.mocked(journeysApi.getVersion).mockReset();
  twin.push.mockClear();
  twin.show.mockClear();
});
afterEach(() => {
  wrapper?.unmount();
  vi.useRealTimers();
  document.body.innerHTML = "";
});

function dragTo(step: string, drop: string) {
  const target = wrapper.find(`[data-drop="${drop}"]`).element;
  const spy = vi.spyOn(document, "elementFromPoint").mockReturnValue(target);
  tile(step).element.dispatchEvent(
    new PointerEvent("pointerdown", {
      button: 0,
      pointerType: "mouse",
      clientX: 0,
      clientY: 0,
      bubbles: true,
    }),
  );
  window.dispatchEvent(new PointerEvent("pointermove", { clientX: 40, clientY: 40 }));
  window.dispatchEvent(new PointerEvent("pointermove", { clientX: 80, clientY: 80 }));
  window.dispatchEvent(new PointerEvent("pointerup", { clientX: 80, clientY: 80 }));
  spy.mockRestore();
}

describe("onglet Parcours", () => {
  // Observation du geste du 07/12 (Axionyx, décision Axionyx 19h43) : le Studio montre ce que fait la tablette.
  it("type sans champ personnalisé : « Formulaire » montré comme sauté (0 s) et absent des chemins possibles", async () => {
    vi.mocked(journeysApi.listJourneys).mockResolvedValue({
      steps: [],
      facts: [],
      visitor_types: [{ ...JSON.parse(JSON.stringify(row)), fields: [], has_form_fields: false }],
    });
    await mounted();
    const form = station("form");
    expect(form.classes()).toContain("journeys-station--skipped");
    expect(form.attributes("aria-label")).toBe(
      "Formulaire, aucun champ personnalisé : la tablette saute cette étape",
    );
    const paths = wrapper.find("[data-testid=journey-paths]").text();
    expect(paths).toContain("Identité › Hôte › Document à signer › Récapitulatif");
    expect(paths).not.toContain("Formulaire");
  });

  it("type avec champ personnalisé : « Formulaire » joué normalement", async () => {
    vi.mocked(journeysApi.listJourneys).mockResolvedValue({
      steps: [],
      facts: [],
      visitor_types: [{ ...JSON.parse(JSON.stringify(row)), has_form_fields: true }],
    });
    await mounted();
    expect(station("form").classes()).not.toContain("journeys-station--skipped");
    expect(station("form").attributes("aria-label")).toBe("Formulaire, ≈ 30 s");
    expect(wrapper.find("[data-testid=journey-paths]").text()).toContain("Hôte › Formulaire ›");
  });

  it("au clavier : flèches pour choisir la station, puis l'étape s'insère après elle", async () => {
    await mounted();
    expect(stations()).toEqual(["identity", "host", "form", "policy", "summary"]);
    const line = wrapper.find(".journeys__line");
    (station("identity").element as HTMLElement).focus();
    await line.trigger("keydown", { key: "ArrowDown" });
    expect(document.activeElement?.getAttribute("data-id")).toBe("host");
    await tile("photo").trigger("click");
    expect(stations()).toEqual(["identity", "host", "photo", "form", "policy", "summary"]);
    expect(live()).toBe("« Photo » ajouté");
  });

  it("Tab entre dans la ligne : un seul arrêt, la première station puis celle choisie", async () => {
    await mounted();
    const stops = () =>
      wrapper.findAll('[role=treeitem][tabindex="0"]').map((el) => el.attributes("data-id"));
    expect(stops()).toEqual(["identity"]);
    await station("policy").trigger("click");
    expect(stops()).toEqual(["policy"]);
  });

  it("sans clavier ni glisser : un clic ouvre les réglages, un clic sur une voie puis sur une étape la remplit", async () => {
    await mounted();
    await station("form").trigger("click");
    expect(wrapper.find("[data-testid=journey-inspector]").exists()).toBe(true);
    await tile("branch").trigger("click");
    await station("branch/otherwise").trigger("click");
    await tile("tasks").trigger("click");
    expect(twin.push.mock.lastCall![1].types.contractor.edges).toContainEqual({
      from: "branch",
      to: "tasks",
    });
  });

  it("par glisser (souris) : l'étape se pose sur le point visé de la ligne", async () => {
    await mounted();
    dragTo("tasks", "after:host");
    await flushPromises();
    expect(stations()).toEqual(["identity", "host", "tasks", "form", "policy", "summary"]);
  });

  it("un aiguillage sur une réponse oui/non donne deux chemins listés", async () => {
    await mounted();
    (station("policy").element as HTMLElement).focus();
    await station("policy").trigger("click");
    await tile("branch").trigger("click");
    dragTo("tasks", "into:branch:0");
    await flushPromises();
    const paths = wrapper.findAll("[data-testid=journey-paths] .journeys-path");
    expect(wrapper.find("[data-testid=journey-paths] h2").text()).toBe("Tous les chemins possibles (2)");
    expect(paths.map((p) => p.find("span").text())).toEqual(
      expect.arrayContaining([
        "Identité › Hôte › Formulaire › Document à signer › Récapitulatif",
        "Identité › Hôte › Formulaire › Document à signer › Points de sécurité › Récapitulatif",
      ]),
    );
    expect(wrapper.text()).toContain("Si Travaux en hauteur ? = Oui");
  });

  it("refuse de retirer l'hôte, avec la phrase, et ne change rien", async () => {
    await mounted();
    (station("host").element as HTMLElement).focus();
    await wrapper.find(".journeys__line").trigger("keydown", { key: "Delete" });
    expect(live()).toBe(
      "L'étape « Hôte » est obligatoire : chaque chemin doit y passer. Elle ne peut pas être retirée.",
    );
    expect(stations()).toEqual(["identity", "host", "form", "policy", "summary"]);
  });

  it("annule et rétablit (Ctrl+Z, Ctrl+Maj+Z)", async () => {
    await mounted();
    await tile("photo").trigger("click");
    expect(stations()).toContain("photo");
    window.dispatchEvent(new KeyboardEvent("keydown", { key: "z", ctrlKey: true }));
    await flushPromises();
    expect(stations()).not.toContain("photo");
    window.dispatchEvent(new KeyboardEvent("keydown", { key: "Z", ctrlKey: true, shiftKey: true }));
    await flushPromises();
    expect(stations()).toContain("photo");
  });

  it("le visiteur suivi allume exactement le chemin de pathFor", async () => {
    await mounted();
    await station("policy").trigger("click");
    await tile("branch").trigger("click");
    dragTo("photo", "into:branch:0");
    await flushPromises();
    await wrapper.find('[data-persona="answer:heights"]').setValue("false");
    const pushed = twin.push.mock.calls.at(-1)![1] as {
      types: Record<string, Parameters<typeof pathFor>[0]>;
    };
    const document_ = pushed.types.contractor;
    const expected = stepsFor(document_, { answers: { heights: false }, facts: {} }).map((n) => n.id);
    const lit = wrapper
      .findAll("[role=treeitem]:not(.journeys-station--branch):not(.journeys-lane)")
      .filter((el) => !el.classes("journeys-station--dim"))
      .map((el) => el.attributes("data-id"));
    expect(lit).toEqual(expected);
    expect(lit).not.toContain("photo");
  });

  it("pousse le brouillon au jumeau à chaque changement", async () => {
    await mounted();
    const before = twin.push.mock.calls.length;
    await tile("photo").trigger("click");
    await flushPromises();
    expect(twin.push.mock.calls.length).toBe(before + 1);
    const [part, sent] = twin.push.mock.calls.at(-1)!;
    expect(part).toBe("journeys");
    expect(pathFor((sent as { types: Record<string, never> }).types.contractor, {})).toContain("photo");
  });

  it("un refus du serveur (422) est dit en phrases et le brouillon local est gardé", async () => {
    vi.mocked(journeysApi.saveDraft).mockResolvedValue({
      ok: false,
      errors: [{ key: "journey.errors.required_step", details: { step: "host" } }],
    });
    await mounted();
    await tile("photo").trigger("click");
    await wrapper.find("[data-testid=journey-save]").trigger("click");
    await flushPromises();
    expect(wrapper.find("[data-testid=journey-checks]").text()).toContain(
      "Chaque chemin doit passer par l'étape « Hôte ».",
    );
    expect(stations()).toContain("photo");
    expect(wrapper.emitted("dirty")!.at(-1)).toEqual([true]);
    expect(wrapper.emitted("saved")).toBeUndefined();
  });

  it("les détails d'une erreur sont dits en clair : station, question, valeur", async () => {
    vi.mocked(journeysApi.saveDraft).mockResolvedValue({
      ok: false,
      errors: [
        { key: "journey.errors.value", details: { node: "policy", value: "false" } },
        { key: "journey.errors.field_kind", details: { node: "policy", field: "heights" } },
        { key: "journey.errors.too_many_nodes", details: { max: 60 } },
        { key: "journey.errors.inconnu_du_front", details: {} },
      ],
    });
    await mounted();
    await tile("photo").trigger("click");
    await wrapper.find("[data-testid=journey-save]").trigger("click");
    await flushPromises();
    const items = wrapper.findAll("[data-testid=journey-checks] li").map((li) => li.text());
    expect(items).toEqual([
      "Une voie de l'aiguillage « Document à signer » cite la valeur « Non », qui n'existe pas.",
      "La question « Travaux en hauteur ? » ne peut pas mener l'aiguillage « Document à signer » (oui/non ou liste seulement, hors champs standard).",
      "Trop d'étapes (60 au plus).",
      "Le parcours est mal formé.",
    ]);
  });

  it("aucun attribut style dans le rendu (CSP sans style en ligne), inspecteur ouvert compris", async () => {
    await mounted({ comparing: true });
    (station("policy").element as HTMLElement).focus();
    await wrapper.find(".journeys__line").trigger("keydown", { key: "Enter" });
    expect(wrapper.find("[data-testid=journey-inspector]").exists()).toBe(true);
    expect(wrapper.element.querySelectorAll("[style]").length).toBe(0);
  });

  it("Échap sur le panneau d'une station le ferme sans rien retirer ni enregistrer (décision 23h37)", async () => {
    await mounted();
    (station("policy").element as HTMLElement).focus();
    await wrapper.find(".journeys__line").trigger("keydown", { key: "Enter" });
    const panel = wrapper.find("[data-testid=journey-inspector]");
    expect(panel.exists()).toBe(true);
    await panel.trigger("keydown", { key: "Escape" });
    await flushPromises();
    expect(wrapper.find("[data-testid=journey-inspector]").exists()).toBe(false);
    expect(stations()).toEqual(["identity", "host", "form", "policy", "summary"]);
    expect(journeysApi.saveDraft).not.toHaveBeenCalled();
    expect(journeysApi.restoreVersion).not.toHaveBeenCalled();
  });

  it("contrôles de l'onglet : au moins 44 px (classes de backoffice.css)", () => {
    const css = readFileSync("app/assets/stylesheets/backoffice.css", "utf8");
    for (const selector of [
      ".journeys-button",
      ".journeys-select",
      ".journeys-check",
      ".journeys-path",
      ".journeys-tile",
    ]) {
      const rule = css
        .split("}")
        .find(
          (block) => block.includes(`body.app ${selector} {`) || block.includes(`body.app ${selector} {\n`),
        );
      const height = Number(/min-height:\s*(\d+)px/.exec(rule ?? "")?.[1]);
      expect(height, selector).toBeGreaterThanOrEqual(44);
    }
  });

  it("Comparer en plein écran : le bandeau va dans la barre de la coquille ; hors plein écran, non", async () => {
    const slot = document.createElement("div");
    slot.id = "studio-full-bar-slot";
    document.body.appendChild(slot);
    await mounted({ comparing: true, full: true });
    expect(slot.querySelector("[data-testid=journey-compare-strip]")).not.toBeNull();
    await wrapper.setProps({ full: false });
    await flushPromises();
    expect(slot.querySelector("[data-testid=journey-compare-strip]")).toBeNull();
    expect(wrapper.find("[data-testid=journey-compare-strip]").exists()).toBe(true);
  });

  it("ordre réel de la coquille : la cible n'est rendue qu'avec full=true ; le bandeau y entre, puis en sort sans orphelin", async () => {
    const full = ref(false);
    const Shell = defineComponent({
      setup: () => () =>
        h("div", { class: "shell" }, [
          full.value ? h("div", { id: "studio-full-bar-slot" }) : null,
          h(JourneysTab, { site: "s1", twin, comparing: true, full: full.value }),
        ]),
    });
    wrapper = mount(Shell, { attachTo: document.body, global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    const strips = () => document.querySelectorAll("[data-testid=journey-compare-strip]");
    expect(strips()).toHaveLength(1);
    expect(document.querySelector("#studio-full-bar-slot")).toBeNull();
    full.value = true;
    await flushPromises();
    const slot = document.querySelector("#studio-full-bar-slot")!;
    expect(slot.querySelector("[data-testid=journey-compare-strip]")).not.toBeNull();
    expect(strips()).toHaveLength(1);
    full.value = false;
    await flushPromises();
    expect(document.querySelector("#studio-full-bar-slot")).toBeNull();
    expect(strips()).toHaveLength(1);
    expect(wrapper.find(".journeys [data-testid=journey-compare-strip]").exists()).toBe(true);
    // Et à nouveau en plein écran : une seule copie, dans la cible.
    full.value = true;
    await flushPromises();
    expect(
      document.querySelector("#studio-full-bar-slot [data-testid=journey-compare-strip]"),
    ).not.toBeNull();
    expect(strips()).toHaveLength(1);
  });

  it("Comparer sans cible de coquille : rien n'est téléporté, aucune erreur", async () => {
    const warn = vi.spyOn(console, "warn");
    await mounted({ comparing: true, full: true });
    expect(wrapper.find("[data-testid=journey-compare-strip]").exists()).toBe(true);
    expect(warn.mock.calls.filter((c) => String(c[0]).includes("Teleport"))).toEqual([]);
    warn.mockRestore();
  });
  describe("brouillon en concurrence (revue E6-M2) et reprise d'une version (j1)", () => {
    it("enregistre avec le jeton du brouillon lu", async () => {
      vi.mocked(journeysApi.saveDraft).mockResolvedValue({
        ok: true,
        draft: { document: draft, sha256: "y", updated_at: "t" },
      });
      await mounted();
      await tile("photo").trigger("click");
      await wrapper.find("[data-testid=journey-save]").trigger("click");
      await flushPromises();
      expect(vi.mocked(journeysApi.saveDraft).mock.calls[0][0]).toBe("contractor");
      expect(vi.mocked(journeysApi.saveDraft).mock.calls[0][2]).toBe("x");
    });

    it("409 : « Modifié par … à HH:MM (fuseau du site) », brouillon local gardé jusqu'à « Recharger »", async () => {
      vi.mocked(journeysApi.saveDraft).mockResolvedValue({
        ok: false,
        stale: { modified_by: "Admin Acme", modified_at: "2026-12-02T21:05:00Z" },
      });
      await mounted({ siteTimeZone: "Europe/Zurich" });
      await tile("photo").trigger("click");
      await wrapper.find("[data-testid=journey-save]").trigger("click");
      await flushPromises();
      const banner = wrapper.find("[data-testid=journey-stale]");
      expect(banner.text()).toContain("Modifié par Admin Acme à 22:05 : rechargez pour voir sa version");
      expect(stations()).toContain("photo");
      expect(wrapper.emitted("dirty")!.at(-1)).toEqual([true]);
      // Un second enregistrement n'écrase pas non plus : le bandeau reste, la ligne locale aussi.
      await wrapper.find("[data-testid=journey-save]").trigger("click");
      await flushPromises();
      expect(stations()).toContain("photo");
      const other = legacyJourney(["identity", "host", "tasks", "summary"], []);
      vi.mocked(journeysApi.listJourneys).mockResolvedValue({
        steps: [],
        facts: [],
        visitor_types: [
          { ...JSON.parse(JSON.stringify(row)), draft: { document: other, sha256: "z", updated_at: "t" } },
        ],
      });
      await banner.find("button").trigger("click");
      await flushPromises();
      expect(stations()).toEqual(["identity", "host", "tasks", "summary"]);
      expect(wrapper.find("[data-testid=journey-stale]").exists()).toBe(false);
    });

    it("reprise d'une version : envoyée avec le jeton ; un 422 est dit en phrases, le brouillon local gardé", async () => {
      vi.mocked(journeysApi.listVersions).mockResolvedValue([
        { id: "v2", number: 2, sha256: "b", frozen_at: "2026-12-01T09:00:00Z" },
      ]);
      vi.mocked(journeysApi.restoreVersion).mockResolvedValue({
        ok: false,
        errors: [{ key: "journey.errors.unknown_field", details: { node: "policy", field: "ancien" } }],
      });
      vi.mocked(journeysApi.getVersion).mockResolvedValue({ ...versionV2, document: oldDoc });
      await mounted({ siteTimeZone: "Europe/Zurich" });
      await tile("photo").trigger("click");
      await wrapper.find("[data-testid=journey-versions-open]").trigger("click");
      await flushPromises();
      await wrapper.find("[data-testid=journey-versions] [data-version=v2]").trigger("click");
      await flushPromises();
      await wrapper.find("[data-testid=journey-restore-ok]").trigger("click");
      await flushPromises();
      expect(vi.mocked(journeysApi.restoreVersion).mock.calls[0]).toEqual(["contractor", "v2", "x"]);
      expect(wrapper.find("[data-testid=journey-checks]").text()).toContain(
        "L'aiguillage « Document à signer » cite la question « ancien », qui n'existe plus.",
      );
      expect(stations()).toContain("photo");
    });

    // Décision Axionyx : reprendre remplace le brouillon CÔTÉ SERVEUR (Ctrl+Z ne défait que le local) ;
    // confirmation comme M1, et Échap / Annuler n'envoient rien (décision 23h37).
    async function openRestore(doc: JourneyDocument = oldDoc) {
      vi.mocked(journeysApi.listVersions).mockResolvedValue([versionV2]);
      vi.mocked(journeysApi.getVersion).mockResolvedValue({ ...versionV2, document: doc });
      vi.mocked(journeysApi.restoreVersion).mockResolvedValue({
        ok: true,
        draft: { document: doc, sha256: "b", updated_at: "t" },
      });
      await mounted({ siteTimeZone: "Europe/Zurich" });
      await wrapper.find("[data-testid=journey-versions-open]").trigger("click");
      await flushPromises();
      await wrapper.find("[data-testid=journey-versions] [data-version=v2]").trigger("click");
      await flushPromises();
    }

    it("confirmation : titre, avant / après ; Échap puis Annuler n'envoient aucun POST restore", async () => {
      await openRestore();
      const panel = wrapper.find("[data-testid=journey-restore-confirm]");
      expect(panel.find("h3").text()).toBe("Reprendre la version n° 2 ?");
      expect(panel.text()).toContain("Le brouillon en cours sera remplacé");
      expect(panel.find("[data-testid=journey-restore-before]").text()).toBe(
        "Identité › Hôte › Formulaire › Document à signer › Récapitulatif",
      );
      expect(panel.find("[data-testid=journey-restore-after]").text()).toBe(
        "Identité › Hôte › Photo › Récapitulatif",
      );
      await panel.trigger("keydown", { key: "Escape" });
      await flushPromises();
      expect(wrapper.find("[data-testid=journey-restore-confirm]").exists()).toBe(false);
      await wrapper.find("[data-testid=journey-versions] [data-version=v2]").trigger("click");
      await flushPromises();
      await wrapper.find("[data-testid=journey-restore-cancel]").trigger("click");
      await flushPromises();
      expect(wrapper.find("[data-testid=journey-restore-confirm]").exists()).toBe(false);
      expect(journeysApi.restoreVersion).not.toHaveBeenCalled();
      expect(stations()).toEqual(["identity", "host", "form", "policy", "summary"]);
    });

    it("Reprendre envoie le POST restore avec le jeton lu, et la ligne devient la version", async () => {
      await openRestore();
      await wrapper.find("[data-testid=journey-restore-ok]").trigger("click");
      await flushPromises();
      expect(vi.mocked(journeysApi.restoreVersion).mock.calls).toEqual([["contractor", "v2", "x"]]);
      expect(stations()).toEqual(["identity", "host", "photo", "summary"]);
    });

    it("version identique au brouillon : ni confirmation ni POST", async () => {
      await openRestore(draft);
      expect(wrapper.find("[data-testid=journey-restore-confirm]").exists()).toBe(false);
      expect(journeysApi.restoreVersion).not.toHaveBeenCalled();
      expect(live()).toBe("Le brouillon est déjà identique à la version n° 2 : rien à reprendre.");
    });
  });

  describe("Comparer : document publié", () => {
    const publishedDoc = legacyJourney(["identity", "host", "form", "summary"], []);
    const marks = () =>
      wrapper
        .findAll("[data-testid=journey-compare-strip] li")
        .map((li) => [li.attributes("data-mark"), li.text()]);
    function listWith(published_version: unknown) {
      vi.mocked(journeysApi.listJourneys).mockResolvedValue({
        steps: [],
        facts: [],
        visitor_types: [{ ...JSON.parse(JSON.stringify(row)), published_version }],
      });
    }

    it("pris dans la prop de la coquille quand elle le porte, sans appel", async () => {
      listWith({ id: "v9", number: 9, sha256: "s", frozen_at: null });
      await mounted({
        comparing: true,
        published: { types: { contractor: { version: "v9", document: publishedDoc } } },
      });
      expect(journeysApi.getVersion).not.toHaveBeenCalled();
      expect(marks()).toContainEqual(["added", "Document à signer ajoutée"]);
      expect(wrapper.find("[data-testid=journey-compare-unavailable]").exists()).toBe(false);
    });

    it("sinon cherché par l'API (published_version.id), une fois par version (cache)", async () => {
      listWith({ id: "v9", number: 9, sha256: "s", frozen_at: null });
      vi.mocked(journeysApi.getVersion).mockResolvedValue({
        id: "v9",
        number: 9,
        sha256: "s",
        frozen_at: null,
        document: publishedDoc,
      });
      await mounted({ comparing: true });
      expect(journeysApi.getVersion).toHaveBeenCalledWith("contractor", "v9");
      expect(marks()).toContainEqual(["added", "Document à signer ajoutée"]);
      await wrapper.setProps({ comparing: false });
      await wrapper.setProps({ comparing: true });
      await flushPromises();
      expect(journeysApi.getVersion).toHaveBeenCalledTimes(1);
    });

    it("à défaut, par la version de la part publiée (published.types[pid].version)", async () => {
      listWith(null);
      vi.mocked(journeysApi.getVersion).mockResolvedValue({
        id: "v4",
        number: 4,
        sha256: "s",
        frozen_at: null,
        document: publishedDoc,
      });
      await mounted({
        comparing: true,
        published: { types: { contractor: { version: "v4", sha256: "s" } } },
      });
      expect(journeysApi.getVersion).toHaveBeenCalledWith("contractor", "v4");
      expect(marks()).toContainEqual(["added", "Document à signer ajoutée"]);
    });

    it("404 : « Chemin publié non disponible », sans erreur", async () => {
      listWith({ id: "v9", number: 9, sha256: "s", frozen_at: null });
      vi.mocked(journeysApi.getVersion).mockRejectedValue(new ApiError(404, {}));
      await mounted({ comparing: true });
      expect(wrapper.find("[data-testid=journey-compare-unavailable]").text()).toBe(
        "Chemin publié non disponible.",
      );
      expect(wrapper.find("[data-testid=journey-load-failed]").exists()).toBe(false);
    });

    it("aucune version publiée : le message, sans appel", async () => {
      listWith(null);
      await mounted({ comparing: true });
      expect(journeysApi.getVersion).not.toHaveBeenCalled();
      expect(wrapper.find("[data-testid=journey-compare-unavailable]").exists()).toBe(true);
    });
  });
});
