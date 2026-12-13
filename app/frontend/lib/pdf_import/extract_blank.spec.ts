// Exigences couvertes : V2 point 16 (import PDF), zw-m1.
// Garde du blanc de tête retiré (extract.ts) prouvée sur des éléments de texte SYNTHÉTIQUES, sans PDF : un morceau collé
// au précédent, sur la même ligne de base, qui commence par une espace. Seule la LARGEUR du blanc décide : une espace de
// largeur normale (0,25 em) est gardée ; un blanc de largeur ≈ 0 (justifié de Chromium) est retiré.
import { describe, expect, it } from "vitest";
import { OPS } from "pdfjs-dist/legacy/build/pdf.mjs";
import type { PDFPageProxy } from "pdfjs-dist";
import { extractPage } from "@/lib/pdf_import/extract";

const SIZE = 10; // corps, en points
const LETTER = 500; // avance d'une lettre, unités de police (0,5 em)
const SPACE = 250; // avance d'une espace normale (0,25 em)

const glyph = (ch: string) =>
  ch === " " ? { unicode: " ", isSpace: true, width: SPACE } : { unicode: ch, isSpace: false, width: LETTER };

// « Bonjour » puis « ␠monde » collé à sa fin, même ligne de base ; largeur du second morceau donnée par blankWidth.
function page(blankWidth: number): PDFPageProxy {
  const first = "Bonjour";
  const firstWidth = first.length * (LETTER / 1000) * SIZE;
  const items = [
    { str: first, transform: [SIZE, 0, 0, SIZE, 100, 700], width: firstWidth, height: SIZE, fontName: "F1" },
    {
      str: " monde",
      transform: [SIZE, 0, 0, SIZE, 100 + firstWidth, 700],
      width: blankWidth + 5 * (LETTER / 1000) * SIZE,
      height: SIZE,
      fontName: "F1",
    },
  ];
  return {
    view: [0, 0, 600, 800],
    pageNumber: 1,
    commonObjs: { get: () => ({ name: "Helvetica", fontMatrix: [0.001, 0, 0, 0.001, 0, 0] }) },
    getTextContent: async () => ({ items }),
    getOperatorList: async () => ({
      fnArray: [OPS.setFont, OPS.showText, OPS.showText],
      argsArray: [["F1", SIZE], [[...first].map(glyph)], [[..." monde"].map(glyph)]],
    }),
  } as unknown as PDFPageProxy;
}

describe("garde du blanc de tête retiré (zw-m1), éléments synthétiques", () => {
  it("espace de tête de largeur NORMALE (0,25 em), morceau collé et même ligne de base : l'espace est GARDÉE", async () => {
    const { runs } = await extractPage(page(0.25 * SIZE), OPS);
    expect(runs.map((r) => r.text)).toEqual(["Bonjour", " monde"]);
  });

  it("même morceau, blanc de largeur ≈ 0 : le blanc est RETIRÉ (pas une espace entre deux mots)", async () => {
    const { runs } = await extractPage(page(0), OPS);
    expect(runs.map((r) => r.text)).toEqual(["Bonjour", "monde"]);
  });
});
