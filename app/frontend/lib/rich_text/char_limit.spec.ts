// Exigences couvertes : V2-17, V2 point 15 (bloc « Texte » : 280 caractères refusés à la frappe, Axionyx 08/12 08h44).
import { describe, expect, it } from "vitest";
import { Editor } from "@tiptap/core";
import { seuilExtensions } from "@/lib/rich_text/extensions";
import { charLimit, codePoints, typedLength } from "@/lib/rich_text/char_limit";
import fixture from "../../../../spec/fixtures/files/layout_text_count.json";

function editor(max: number, text: string) {
  return new Editor({
    extensions: [
      ...seuilExtensions({ profile: "layout", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
      charLimit(max),
    ],
    content: { type: "doc", content: [{ type: "paragraph", content: [{ type: "text", text }] }] },
  });
}

describe("plafond de caractères tapés (profil layout)", () => {
  it("collage trop long : refusé ET signalé avec le nombre de caractères qu'il aurait fait", () => {
    const refused: number[] = [];
    const e = new Editor({
      extensions: [
        ...seuilExtensions({ profile: "layout", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
        charLimit(10, (count) => refused.push(count)),
      ],
      content: { type: "doc", content: [{ type: "paragraph", content: [{ type: "text", text: "12345" }] }] },
    });
    // Collage tel que ProseMirror le marque (meta uiEvent « paste ») ; jsdom n'a pas de ClipboardEvent.
    e.view.dispatch(e.state.tr.insertText("abcdefgh", 6).setMeta("uiEvent", "paste"));
    expect(e.state.doc.textContent).toBe("12345");
    expect(refused).toEqual([13]);
    e.commands.insertContentAt(6, "x"); // frappe sous le plafond : acceptée, aucun nouveau message
    expect(refused).toEqual([13]);
    e.destroy();
  });

  // Revue de code dc-m3 : la même transaction refiltrée (contrôle à blanc) ne repose pas le message ; un second collage, si.
  it("collage refusé : un seul signalement par transaction, même filtrée deux fois", () => {
    const refused: number[] = [];
    const e = new Editor({
      extensions: [
        ...seuilExtensions({ profile: "layout", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
        charLimit(10, (count) => refused.push(count)),
      ],
      content: { type: "doc", content: [{ type: "paragraph", content: [{ type: "text", text: "12345" }] }] },
    });
    const tr = e.state.tr.insertText("abcdefgh", 6).setMeta("uiEvent", "paste");
    expect(e.state.applyTransaction(tr).state).toBe(e.state); // contrôle à blanc : refusée, rien appliqué
    e.view.dispatch(tr); // puis l'envoi réel de la même transaction
    expect(refused).toEqual([13]);
    e.view.dispatch(e.state.tr.insertText("abcdefghij", 6).setMeta("uiEvent", "paste"));
    expect(refused).toEqual([13, 15]);
    e.destroy();
  });

  it.each(fixture.texts)("contrat client = serveur, texte seul : $_", ({ text, typed }) => {
    expect(codePoints(text)).toBe(typed);
  });

  // kn-m1 (revue de code de b409fb36, Axionyx 09/12 08:54Z) : le compteur ne laisse jamais taper ce que l'enregistrement
  // refuserait : 279 saisis dont U+0958 = 280 en NFC ; un caractère de plus est refusé à la frappe.
  it("U+0958 compte 2 (NFC) : au plafond, la frappe suivante est refusée", () => {
    const e = editor(280, "\u0958" + "a".repeat(278));
    expect(typedLength(e.state.doc)).toBe(280);
    e.commands.insertContentAt(2, "a");
    expect(typedLength(e.state.doc)).toBe(280);
    e.destroy();
  });

  it("contrat client = serveur : la fixture partagée compte comme KioskLayoutDocument#typed_length", () => {
    const e = new Editor({
      extensions: seuilExtensions({ profile: "layout", variableLabel: (k) => k, smartBlockLabel: (k) => k }),
      content: fixture.doc,
    });
    expect(typedLength(e.state.doc)).toBe(fixture.typed);
    e.destroy();
  });

  it("compte en points de code comme le serveur : un émoji vaut 1, NUL ôté, forme NFC", () => {
    const e = editor(280, "Bienvenue 👋");
    expect(typedLength(e.state.doc)).toBe(11);
    expect(codePoints("e\u0301")).toBe(1); // é décomposé : 1 en NFC
    expect(codePoints("a\u0000b")).toBe(2);
    e.destroy();
  });

  it("refuse la frappe qui dépasse, accepte jusqu'au plafond et ce qui raccourcit", () => {
    const e = editor(10, "123456789");
    e.commands.insertContentAt(10, "0");
    expect(typedLength(e.state.doc)).toBe(10);
    e.commands.insertContentAt(11, "X"); // 11e caractère : refusé
    expect(typedLength(e.state.doc)).toBe(10);
    e.commands.insertContentAt(1, "abc"); // collage qui dépasserait : refusé en entier
    expect(e.state.doc.textContent).toBe("1234567890");
    e.commands.deleteRange({ from: 1, to: 3 });
    expect(typedLength(e.state.doc)).toBe(8);
    e.destroy();
  });
});
