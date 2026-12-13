// Exigences couvertes : V2 point 15, ADM-13 (recontrôle du 02/12 18h24) : l'écran dit « vide » exactement quand le
// serveur tient la langue pour absente — un seul jugement, clé blank de config/rich_text_schema.yml.
import { describe, expect, it } from "vitest";
import { isBlank, isBlankText, type RichDoc } from "./schema";
import schema from "@/lib/rich_text_schema.json";

const doc = (content: unknown[]) => ({ type: "doc", content }) as RichDoc;
const para = (text: string) => ({ type: "paragraph", content: [{ type: "text", text }] });

const cp = (...codes: number[]) => String.fromCodePoint(...codes);

describe("vide : blancs Unicode et invisibles (partagé avec Ruby)", () => {
  // Construits par point de code : un caractère invisible écrit tel quel dans le source ne se relit pas.
  it.each([
    cp(0xa0),
    cp(0x2003),
    cp(0x3000),
    cp(0x200b),
    cp(0xfeff),
    cp(0x200e),
    cp(0x200f),
    cp(0x3164),
    cp(0xa0, 0x200b, 0x20, 0x09, 0xfeff),
  ])("%j est vide", (blank) => {
    expect(isBlank(doc([para(blank)]))).toBe(true);
  });
  it("chaque invisible du schéma est retiré ; une lettre ou une pastille ne l'est pas", () => {
    for (const hex of schema.blank.invisible)
      expect(isBlankText(String.fromCodePoint(parseInt(hex, 16)))).toBe(true);
    expect(isBlank(doc([para(`${cp(0xa0)}Casque${cp(0xa0)}`)]))).toBe(false);
    const chip = { type: "paragraph", content: [{ type: "variable", attrs: { key: "tenant.name" } }] };
    expect(isBlank(doc([chip]))).toBe(false);
  });
  it("un tableau aux cellules vides est vide ; une image ne l'est pas", () => {
    const cell = { type: "tableCell", content: [para(cp(0xa0))] };
    expect(isBlank(doc([{ type: "table", content: [{ type: "tableRow", content: [cell] }] }]))).toBe(true);
    expect(isBlank(doc([{ type: "image", attrs: { asset: "x", sha256: "y" } }]))).toBe(false);
  });
});
