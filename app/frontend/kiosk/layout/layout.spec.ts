// Exigences couvertes : V2-17 F : répartition des blocs par gabarit et orientation,
// ordre du document, repli des blocs obligatoires, absence de mise en page = rendu d'avant.
import { describe, expect, it } from "vitest";
import { arrange, blockText, layoutVars, type LayoutDocument } from "@/kiosk/layout/layout";

const blocks = [
  { id: "logo", kind: "logo", props: { align: "start", size: "m" } },
  { id: "site_name", kind: "site_name", props: {} },
  { id: "title", kind: "title", props: { size: "l" }, text: { fr: "Bienvenue", de: "Willkommen" } },
  { id: "actions", kind: "actions", props: {} },
  { id: "language", kind: "language", props: {} },
  { id: "privacy", kind: "privacy_link", props: {} },
];
const doc = (orientations: LayoutDocument["orientations"]): LayoutDocument => ({
  schema: 1,
  blocks,
  orientations,
});
const ids = (list: { id: string }[]) => list.map((b) => b.id);

describe("moteur de gabarits", () => {
  const d = doc({
    landscape: {
      template: "split",
      zones: { aside: ["logo", "site_name", "language"], main: ["title", "actions"], footer: ["privacy"] },
    },
    portrait: {
      template: "stack",
      zones: { main: ["logo", "site_name", "title", "actions", "language"], footer: ["privacy"] },
    },
  });

  it("répartit par orientation, dans l'ordre du document", () => {
    expect(arrange(d, "landscape")).toEqual(expect.objectContaining({ template: "split" }));
    const land = arrange(d, "landscape")!;
    expect([ids(land.zones.aside), ids(land.zones.main), ids(land.zones.footer)]).toEqual([
      ["logo", "site_name", "language"],
      ["title", "actions"],
      ["privacy"],
    ]);
    const port = arrange(d, "portrait")!;
    expect(port.template).toBe("stack");
    expect(ids(port.zones.main)).toEqual(["logo", "site_name", "title", "actions", "language"]);
    expect(port.zones.aside).toEqual([]);
  });

  it("mêmes zones pour les 4 gabarits ; ignore une zone inconnue, un bloc inconnu et un bloc placé deux fois", () => {
    const odd = doc({
      landscape: {
        template: "stack",
        zones: {
          header: ["logo"],
          main: ["title", "nope", "title", "actions"],
          footer: ["language", "privacy"],
        },
      },
    });
    const land = arrange(odd, "landscape")!;
    expect(land.zones.aside).toEqual([]);
    for (const template of ["split", "stack", "centered", "full_bleed"])
      expect(
        ids(
          arrange(doc({ portrait: { template, zones: { aside: ["logo"], main: ["actions"] } } }), "portrait")!
            .zones.aside,
        ),
      ).toEqual(["logo"]);
    expect(ids(land.zones.main)).toEqual(["title", "actions"]);
  });

  it("rend toujours les obligatoires (actions, langue, confidentialité), même oubliés", () => {
    const missing = doc({ landscape: { template: "centered", zones: { main: ["title"] } } });
    const land = arrange(missing, "landscape")!;
    expect(ids(land.zones.main)).toEqual(["title", "actions"]);
    expect(ids(land.zones.footer)).toEqual(["language", "privacy"]);
  });

  it("sans mise en page, schéma inconnu ou gabarit inconnu : rien (rendu d'avant)", () => {
    expect(arrange(null, "landscape")).toBeNull();
    expect(arrange({ ...d, schema: 2 }, "landscape")).toBeNull();
    expect(arrange(doc({ landscape: { template: "free", zones: {} } }), "landscape")).toBeNull();
  });

  it("texte par langue avec repli, variables de thème fermées", () => {
    expect(blockText(blocks[2] as never, "de")).toBe("Willkommen");
    expect(blockText(blocks[2] as never, "en")).toBe("Bienvenue");
    expect(blockText(blocks[0] as never, "fr", "Accueil")).toBe("Accueil");
    expect(layoutVars({ schema: 1, theme: { radius: "l", font_scale: "s" } })).toEqual({
      "--kiosk-radius": "24px",
      "--kiosk-font-scale": "0.92",
    });
    expect(layoutVars({ schema: 1, theme: { radius: "url(x)" } })["--kiosk-radius"]).toBe("16px");
  });
});
