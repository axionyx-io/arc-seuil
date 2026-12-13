import { paletteColor } from "@/lib/rich_text/paste";
// Exigences couvertes : V2 point 16, M12 (import dans les éditeurs Long, E-mail ET Court), CDC de la V2 §16 (images reprises,
// mise en forme ramenée au schéma fermé).
import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { IMAGE_MARK } from "./model";
import type { RichDoc } from "@/lib/rich_text/schema";
import { classify, flattened, imageMarks, placeImages, textShare, toDoc } from "./document";

const html = `<h2>Accès</h2><p>Texte <strong>gras</strong> <span style="color:#c00000">rouge</span>.</p><ul><li><p>Un</p></li></ul><table><tr><td><p>A</p></td><td><p>B</p></td></tr></table><p>${IMAGE_MARK}0⁣</p>`;

describe("du HTML reconstruit au document de l'éditeur", () => {
  it("profil Long : titres, listes, tableaux, gras, couleur de la palette, marqueur d'image", () => {
    const doc = toDoc(html, "long");
    const types = doc.content.map((n) => n.type);
    expect(types).toEqual(["heading", "paragraph", "bulletList", "table", "paragraph"]);
    const marks = JSON.stringify(doc);
    expect(marks).toContain('"type":"bold"');
    expect(marks).toMatch(/"color":"red[^"]*"/);
    expect(imageMarks(doc)).toEqual([0]);
  });

  it("profil Court : tout devient paragraphes, le texte reste entier, et le rapport le dit", () => {
    const doc = toDoc(html, "short");
    expect(new Set(doc.content.map((n) => n.type))).toEqual(new Set(["paragraph"]));
    const text = JSON.stringify(doc);
    for (const word of ["Accès", "gras", "rouge", "Un", "A", "B"]) expect(text).toContain(word);
    expect(flattened("short")).toEqual(["heading", "bulletList", "table", "image"]);
    expect(flattened("long")).toEqual([]);
    expect(flattened("email")).toEqual([]);
  });

  it("images : le marqueur devient l'image téléversée ; une image refusée est comptée, jamais laissée en marqueur", () => {
    const doc = toDoc(html, "long");
    const asset = { asset: "01a2b3c4-0000-7000-8000-000000000000", sha256: "a".repeat(64) };
    const placed = placeImages(doc, "long", [asset]);
    expect(placed.doc.content.at(-1)).toEqual({ type: "image", attrs: { ...asset, alt: "" } });
    expect(placed.missing).toBe(0);
    const refused = placeImages(doc, "long", [null]);
    expect(refused.missing).toBe(1);
    expect(JSON.stringify(refused.doc)).not.toContain("PDFIMG");
    expect(placeImages(toDoc(html, "short"), "short", [asset]).missing).toBe(1);
  });

  it("aucun attribut style ne passe au navigateur : couleur et alignement en classes du schéma", () => {
    const out = classify(
      `<p style="text-align:center">a <span style="color:#c00000">b</span> <span style="color:#111111">c</span></p><p style="text-align:right">d</p>`,
    );
    expect(out).not.toMatch(/style=/);
    expect(out).toMatch(
      /<p class="rt-al-center">a <span class="rt-c-red[^"]*">b<\/span> <span>c<\/span><\/p><p class="rt-al-right">d<\/p>/,
    );
    const doc = toDoc(out, "long");
    expect(doc.content[0]!.attrs?.textAlign).toBe("center");
  });

  it("retour à la ligne d'une adresse : gardé jusqu'à l'éditeur", () => {
    const doc = toDoc("<p>Acme SA<br>Service accueil</p>", "long");
    expect(doc.content[0]!.content!.map((n) => n.type)).toEqual(["text", "hardBreak", "text"]);
  });

  it("justifié (politique (E) du 08/12) : gardé jusqu'à l'éditeur", () => {
    const out = classify(`<p style="text-align:justify">Texte justifié.</p>`);
    expect(out).toBe('<p class="rt-al-justify">Texte justifié.</p>');
    expect(toDoc(out, "long").content[0]!.attrs?.textAlign).toBe("justify");
  });

  it("image : largeur et place d'origine reprises (un logo n'est jamais étendu à toute la largeur, geste 08/12 M1)", () => {
    const asset = { asset: "01a2b3c4-0000-7000-8000-000000000000", sha256: "a".repeat(64) };
    const placed = placeImages(toDoc(html, "long"), "long", [asset], [{ width: 25, align: "left" }]);
    expect(placed.doc.content.at(-1)).toEqual({
      type: "image",
      attrs: { ...asset, alt: "", width: 25, align: "left" },
    });
  });

  it("bleu marine d'un titre Word (#17365d) : une teinte bleue de la palette, jamais un gris-noir (geste 08/12)", () => {
    expect(paletteColor("#17365d")).toMatch(/^(sky|blue)-9/);
  });

  it("titres colorés : la couleur reste (titre bleu foncé jamais rendu noir en silence, geste 08/12)", () => {
    const doc = toDoc(`<h2><span style="color:#365f91">Arrivée</span></h2>`, "long");
    expect(JSON.stringify(doc)).toMatch(/"color":"[a-z]/);
  });

  it("part du texte reprise : caractères visibles du document sur ceux du PDF", () => {
    const doc = toDoc("<p>abcd efgh</p>", "long");
    expect(textShare(doc, 8)).toBe(1);
    expect(textShare(doc, 16)).toBe(0.5);
  });
});

describe("visibleChars : compte de la limite du champ, IDENTIQUE au serveur (pc-M1, revue de code 07h52)", () => {
  // Même fixture que spec/services/rich_text/document_text_length_spec.rb (RichText::Document#text_length).
  const fixture = JSON.parse(readFileSync("spec/fixtures/rich_text/char_count.json", "utf8")) as {
    doc: RichDoc;
    expected: number;
    utf16_units: number;
  };

  it("points de code (String#length de Ruby), NFC, NUL effacé, +1 par donnée : le nombre du serveur", async () => {
    const { visibleChars } = await import("./document");
    expect(visibleChars(fixture.doc)).toBe(fixture.expected);
  });

  it("la fixture est bien hors plan de base : en unités UTF-16 (.length JS) le compte serait différent", () => {
    expect(fixture.utf16_units).not.toBe(fixture.expected);
  });
});
