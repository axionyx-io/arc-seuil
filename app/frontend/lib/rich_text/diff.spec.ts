// Exigences couvertes : ADM-07, V2 point 15 (geste réel du 02/12, M1) : comparaison de deux versions d'un règlement.
import { describe, expect, it } from "vitest";
import { blocks, diffDocs, diffWords } from "./diff";
import type { RichDoc } from "./schema";

const p = (text: string) => ({ type: "paragraph", content: [{ type: "text", text }] });
const doc = (...content: object[]) => ({ type: "doc", content }) as unknown as RichDoc;

describe("comparaison de versions", () => {
  it("mot à mot dans un paragraphe modifié", () => {
    expect(diffWords("Port du casque obligatoire", "Port du gilet obligatoire")).toEqual([
      { op: "eq", text: "Port du ", marks: [] },
      { op: "del", text: "casque", marks: [] },
      { op: "add", text: "gilet", marks: [] },
      { op: "eq", text: " obligatoire", marks: [] },
    ]);
  });

  it("blocs inchangés, ajoutés, retirés et modifiés ; puces numérotées et variables lisibles", () => {
    const before = doc(p("Bienvenue"), p("Port du casque"), p("Fin"));
    const after = doc(
      p("Bienvenue"),
      p("Port du gilet"),
      { type: "orderedList", content: [{ type: "listItem", content: [p("Signer")] }] },
      {
        type: "paragraph",
        content: [
          { type: "text", text: "Chez " },
          { type: "variable", attrs: { key: "tenant.name" } },
        ],
      },
    );
    const rows = diffDocs(before, after);
    expect(rows.map((r) => r.op)).toEqual(["eq", "mod", "del", "add", "add"]);
    expect(rows[3]?.parts[0]?.text).toBe("1. Signer");
    // Pastille : le libellé de l'éditeur, jamais la clé brute (geste du 03/12, « Comparer » montrait [tenant.name]).
    const labelled = diffDocs(before, after, (key) => (key === "tenant.name" ? "Entité" : key));
    const chip = labelled[4]?.parts.find((part) => part.marks.includes("variable"));
    expect(chip?.text).toBe("Entité");
    expect(labelled.flatMap((r) => r.parts.map((part) => part.text)).join("")).not.toContain("tenant.name");
  });

  it("deux versions identiques : aucune différence ; document absent : tout ajouté", () => {
    expect(diffDocs(doc(p("A")), doc(p("A"))).every((r) => r.op === "eq")).toBe(true);
    expect(diffDocs(null, doc(p("A"))).map((r) => r.op)).toEqual(["add"]);
    expect(blocks(doc(p("  ")))).toEqual([]);
  });

  it("N2 : une mise en forme seule (italique) est une différence, dite en clair ; l'alignement aussi", () => {
    const before = doc(p("Port du casque"));
    const after = doc({
      type: "paragraph",
      attrs: { textAlign: "center" },
      content: [
        { type: "text", text: "Port du " },
        { type: "text", text: "casque", marks: [{ type: "italic" }] },
      ],
    });
    const rows = diffDocs(before, after);
    expect(rows.map((r) => r.op)).toEqual(["mod"]);
    expect(rows[0]?.formats).toEqual([{ text: "casque", before: [], after: ["italic"] }]);
    expect(rows[0]?.block).toEqual({ before: [], after: ["textAlign:center"] });
    const color = doc({
      type: "paragraph",
      content: [
        { type: "text", text: "Port du casque", marks: [{ type: "textStyle", attrs: { color: "red-700" } }] },
      ],
    });
    expect(diffDocs(before, color)[0]?.op).toBe("mod");
  });
});
