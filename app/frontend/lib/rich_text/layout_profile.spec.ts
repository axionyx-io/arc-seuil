// Exigences couvertes : V2-17 + point 15 « tous les textes » : profil « layout » du bloc Texte de
// l'accueil : l'éditeur n'a ni taille, ni police, ni alignement, ni retrait, ni surlignage ; collés, ils sont écartés.
import { afterEach, describe, expect, it } from "vitest";
import { Editor } from "@tiptap/core";
import { seuilExtensions } from "./extensions";
import { allows, blockAttrsAllowed, styleAllowed } from "./schema";

let editor: Editor | null = null;
afterEach(() => editor?.destroy());
const open = (profile: "layout" | "short", content: string) =>
  (editor = new Editor({
    extensions: seuilExtensions({ profile, variableLabel: (k) => k, smartBlockLabel: (k) => k }),
    content,
  }));
const pasted =
  '<p class="rt-al-center rt-in-1"><span class="rt-c-red-700 rt-s-2xl rt-f-serif">Bienvenue</span> <mark>ici</mark></p>';

describe("profil « layout » (bloc Texte de l'accueil)", () => {
  it("permet couleur, gras, italique, souligné, lien ; pas taille, police, alignement, surlignage", () => {
    expect(styleAllowed("layout", "color")).toBe(true);
    expect(styleAllowed("layout", "size")).toBe(false);
    expect(styleAllowed("layout", "font")).toBe(false);
    expect(blockAttrsAllowed("layout")).toBe(false);
    expect(["bold", "italic", "underline", "link"].every((m) => allows("layout", m))).toBe(true);
    expect(allows("layout", "highlight")).toBe(false);
    expect(styleAllowed("short", "size") && blockAttrsAllowed("short")).toBe(true);
  });

  it("au chargement ou au collage, taille, police, alignement, retrait et surlignage sont écartés ; la couleur reste", () => {
    const json = JSON.stringify(open("layout", pasted).getJSON());
    expect(json).toContain('"color":"red-700"');
    expect(json).not.toMatch(/"size"|"font"|textAlign|indent|highlight/);
  });

  it("le profil Court les garde (aucune régression)", () => {
    const json = JSON.stringify(open("short", pasted).getJSON());
    expect(json).toMatch(/"size"/);
    expect(json).toMatch(/textAlign/);
  });
});
