// Exigences couvertes : V2 point 15 (éditeur type Word), G10 / Qc (blocs obligatoires des e-mails), ADR-0030 §1-2
// (le document de l'éditeur suit le schéma fermé ; aucun style en ligne).
import { afterEach, describe, expect, it } from "vitest";
import { Editor } from "@tiptap/core";
import { NodeSelection, TextSelection } from "@tiptap/pm/state";
import { countSmartBlocks, seuilExtensions } from "./extensions";

const blocks = ["visit_details", "arrival_qr", "visit_links"].map((kind) => ({
  type: "smartBlock",
  attrs: { kind },
}));
const doc = {
  type: "doc",
  content: [{ type: "paragraph", content: [{ type: "text", text: "Bonjour" }] }, ...blocks],
};
let editor: Editor | null = null;
function open() {
  editor = new Editor({
    extensions: seuilExtensions({ profile: "email", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
    content: doc,
  });
  return editor;
}
afterEach(() => editor?.destroy());

describe("éditeur : blocs obligatoires des e-mails (G10)", () => {
  it("garde chaque bloc quand on tape sur un bloc sélectionné, ou qu'on l'efface", () => {
    const e = open();
    const pos = e.state.doc.child(0).nodeSize + e.state.doc.child(1).nodeSize; // arrival_qr
    e.view.dispatch(e.state.tr.setSelection(NodeSelection.create(e.state.doc, pos)));
    e.commands.insertContent("Parking");
    e.commands.deleteSelection();
    e.commands.selectAll();
    e.commands.deleteSelection();
    expect(countSmartBlocks(e.state.doc)).toEqual({ visit_details: 1, arrival_qr: 1, visit_links: 1 });
  });

  it("laisse écrire autour des blocs et le document reste dans le schéma, sans style en ligne", () => {
    const e = open();
    e.view.dispatch(e.state.tr.setSelection(TextSelection.create(e.state.doc, 8)));
    e.chain().toggleBold().insertContent(" Marie").run();
    const json = e.getJSON();
    expect(json.content?.[0]?.content?.at(-1)).toEqual({
      type: "text",
      text: " Marie",
      marks: [{ type: "bold" }],
    });
    expect(json.content?.filter((n) => n.type === "smartBlock").map((n) => n.attrs?.kind)).toEqual([
      "visit_details",
      "arrival_qr",
      "visit_links",
    ]);
    expect(e.getHTML()).not.toMatch(/style=/);
  });
});

describe("éditeur : insertion d'image (contrôle du code de d3eb7b8e, l3)", () => {
  const image = { asset: "img_a", sha256: "a".repeat(64), alt: "Plan", url: "" };

  it("n'écrase jamais l'image sélectionnée : la nouvelle va juste après", () => {
    editor = new Editor({
      extensions: seuilExtensions({ profile: "long", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
      content: { type: "doc", content: [{ type: "paragraph", content: [{ type: "text", text: "Plan" }] }] },
    });
    const e = editor;
    e.commands.focus("end");
    e.commands.insertRichImage(image);
    // Image cliquée pour la régler (largeur, alignement) : elle est sélectionnée, puis on en insère une autre.
    let at = -1;
    e.state.doc.descendants((node, pos) => {
      if (node.type.name === "image") at = pos;
    });
    e.view.dispatch(e.state.tr.setSelection(NodeSelection.create(e.state.doc, at)));
    e.commands.insertRichImage({ ...image, asset: "img_b" });
    const assets: string[] = [];
    e.state.doc.descendants((node) => {
      if (node.type.name === "image") assets.push(node.attrs.asset as string);
    });
    expect(assets).toEqual(["img_a", "img_b"]);
  });

  // l5 (revue de 629acff8, Axionyx 03h35) : juste après l'insertion, l'image ne doit pas rester sélectionnée, sinon la
  // frappe suivante ou un tableau inséré la remplace (perte du travail de l'utilisateur).
  function afterImage() {
    editor = new Editor({
      extensions: seuilExtensions({ profile: "long", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
      content: { type: "doc", content: [{ type: "paragraph", content: [{ type: "text", text: "Plan" }] }] },
    });
    editor.commands.focus("end");
    editor.commands.insertRichImage(image);
    return editor;
  }
  const kinds = (e: Editor) => {
    const out: string[] = [];
    e.state.doc.forEach((node) => out.push(node.type.name));
    return out;
  };

  it("insérer une image puis taper « a » : l'image ET « a » (l5)", () => {
    const e = afterImage();
    e.commands.insertContent("a");
    expect(kinds(e).filter((k) => k === "image")).toHaveLength(1);
    expect(e.state.doc.textContent).toBe("Plana");
    expect(e.state.doc.lastChild?.textContent).toBe("a"); // « a » après l'image, pas dans le paragraphe d'avant
  });

  it("insérer une image puis un tableau : l'image ET le tableau (l5)", () => {
    const e = afterImage();
    e.commands.insertTable({ rows: 2, cols: 2 });
    expect(kinds(e).filter((k) => k === "image")).toHaveLength(1);
    expect(kinds(e).indexOf("table")).toBeGreaterThan(kinds(e).indexOf("image"));
  });
});
