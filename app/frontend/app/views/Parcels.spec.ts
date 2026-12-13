// Exigences couvertes : OPT-01 (colis à l'accueil, photo de l'étiquette). MEDIUM du ci-fresh du gel 9c03b31d : la photo
// est réduite dans le navigateur en asynchrone ; un clic sur « Enregistrer » avant la fin enregistrait le colis SANS
// photo, en silence. L'enregistrement attend la réduction et le bouton est désactivé pendant ce temps.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import Parcels from "./Parcels.vue";
import { createAppI18n } from "@/lib/i18n";
import { api } from "@/lib/api";

vi.mock("@/lib/api", async (importOriginal) => ({ ...(await importOriginal<object>()), api: vi.fn() }));

const list = {
  sites: [{ public_id: "s1", name: "Hall" }],
  site: { public_id: "s1", name: "Hall", time_zone: "Europe/Zurich" },
  awaiting: [],
  closed: [],
};
const parcel = { id: "p1", recipient: "David Favre", notified: true };

describe("Parcels : photo de l'étiquette en cours de réduction (OPT-01)", () => {
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    document.body.innerHTML = "";
  });

  it("désactive l'enregistrement pendant la réduction et n'enregistre jamais le colis sans la photo", async () => {
    let finishReduction: (bitmap: unknown) => void = () => {};
    vi.stubGlobal(
      "createImageBitmap",
      vi.fn(() => new Promise((resolve) => (finishReduction = resolve))), // réduction ralentie : finie à la main
    );
    vi.spyOn(HTMLCanvasElement.prototype, "getContext").mockReturnValue(null);
    vi.spyOn(HTMLCanvasElement.prototype, "toBlob").mockImplementation(function (callback: BlobCallback) {
      callback(new Blob(["jpeg-réduite"], { type: "image/jpeg" }));
    });
    const posted: FormData[] = [];
    vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
      if (path.startsWith("/app/parcels/recipients"))
        return { recipients: [{ login: "d.favre", name: "David Favre" }] };
      if (init?.method === "POST") {
        posted.push(init.body as FormData);
        return { parcel };
      }
      return list;
    });

    vi.useFakeTimers();
    const wrapper = mount(Parcels, { attachTo: document.body, global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    await wrapper.find("#parcel-recipient-search").setValue("Fav");
    await wrapper.find("#parcel-recipient-search").trigger("input");
    vi.advanceTimersByTime(300);
    await flushPromises();
    await wrapper
      .findAll("ul.choices button")
      .find((b) => b.text().includes("David Favre"))!
      .trigger("click");
    await wrapper.find("#parcel-carrier").setValue("La Poste");
    vi.useRealTimers();

    const input = wrapper.find("#parcel-label");
    Object.defineProperty(input.element, "files", {
      value: [new File(["photo"], "IMG.JPG", { type: "image/jpeg" })],
    });
    await input.trigger("change");
    const submit = wrapper.find("button[type='submit']");
    expect(submit.attributes("disabled")).toBeDefined(); // réduction en cours : bouton désactivé
    expect(submit.attributes("aria-busy")).toBe("true");

    await wrapper.find("form[data-testid='parcel-new']").trigger("submit"); // Entrée au clavier pendant la réduction
    await flushPromises();
    expect(posted).toHaveLength(0); // rien n'est parti avant la fin de la réduction

    finishReduction({ width: 3000, height: 2000 });
    await flushPromises();
    expect(posted).toHaveLength(1);
    expect(posted[0].get("label_photo")).toBeInstanceOf(Blob); // la photo choisie est bien envoyée
    expect(wrapper.find("button[type='submit']").attributes("disabled")).toBeUndefined();
  });

  it("n'envoie pas une photo retirée pendant sa réduction", async () => {
    let finishReduction: (bitmap: unknown) => void = () => {};
    vi.stubGlobal(
      "createImageBitmap",
      vi.fn(() => new Promise((resolve) => (finishReduction = resolve))),
    );
    vi.spyOn(HTMLCanvasElement.prototype, "getContext").mockReturnValue(null);
    vi.spyOn(HTMLCanvasElement.prototype, "toBlob").mockImplementation(function (callback: BlobCallback) {
      callback(new Blob(["jpeg-réduite"], { type: "image/jpeg" }));
    });
    const posted: FormData[] = [];
    vi.mocked(api).mockImplementation(async (path: string, init?: RequestInit) => {
      if (path.startsWith("/app/parcels/recipients"))
        return { recipients: [{ login: "d.favre", name: "David Favre" }] };
      if (init?.method === "POST") {
        posted.push(init.body as FormData);
        return { parcel };
      }
      return list;
    });
    vi.useFakeTimers();
    const wrapper = mount(Parcels, { attachTo: document.body, global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    await wrapper.find("#parcel-recipient-search").setValue("Fav");
    await wrapper.find("#parcel-recipient-search").trigger("input");
    vi.advanceTimersByTime(300);
    await flushPromises();
    await wrapper
      .findAll("ul.choices button")
      .find((b) => b.text().includes("David Favre"))!
      .trigger("click");
    await wrapper.find("#parcel-carrier").setValue("La Poste");
    vi.useRealTimers();
    const input = wrapper.find("#parcel-label");
    const files = { value: [new File(["photo"], "IMG.JPG", { type: "image/jpeg" })] as File[] };
    Object.defineProperty(input.element, "files", { get: () => files.value });
    await input.trigger("change"); // photo choisie, réduction en cours…
    files.value = [];
    await input.trigger("change"); // … puis retirée
    expect(wrapper.find("button[type='submit']").attributes("disabled")).toBeUndefined();
    finishReduction({ width: 3000, height: 2000 }); // la réduction d'avant finit après
    await flushPromises();
    await wrapper.find("form[data-testid='parcel-new']").trigger("submit");
    await flushPromises();
    expect(posted).toHaveLength(1);
    expect(posted[0].get("label_photo")).toBeNull();
  });
});

// Exigences couvertes : OPT-01 (audit neutre du 26/11, simulation démo du 27/11) : le plafond des relances se lit sur la
// ligne du colis, « 3/3 » et « plafond atteint », plus seulement dans le libellé d'un réglage.
describe("Parcels : plafond des relances sur la ligne du colis (OPT-01)", () => {
  afterEach(() => vi.restoreAllMocks());

  it("affiche la relance n/3 et le plafond atteint", async () => {
    const awaiting = [
      {
        ...parcel,
        id: "p2",
        carrier: "La Poste",
        received_at: "2026-11-27T08:00:00Z",
        reminders: 1,
        reminders_max: 3,
      },
      {
        ...parcel,
        id: "p3",
        carrier: "DHL",
        received_at: "2026-11-27T08:00:00Z",
        reminders: 3,
        reminders_max: 3,
      },
    ];
    vi.mocked(api).mockResolvedValue({ ...list, awaiting });
    const wrapper = mount(Parcels, { global: { plugins: [createAppI18n("fr")] } });
    await flushPromises();
    const cells = wrapper.findAll("[data-testid='parcel-reminders']").map((c) => c.text());
    expect(cells[0]).toBe("1/3");
    expect(cells[1]).toContain("3/3");
    expect(cells[1]).toContain("plafond atteint");
  });
});
