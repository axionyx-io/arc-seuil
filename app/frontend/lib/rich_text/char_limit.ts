// Plafond de caractères TAPÉS d'un champ riche (bloc « Texte » de l'accueil, profil layout : 280 ; Axionyx 08/12 08h44) :
// même compte que la règle du serveur qui borne ce bloc (KioskLayoutDocument#typed_length, tx-m1 tranché le 08/12 07h18,
// plus stricte que RichText::Document) : texte en points de code, une donnée insérée comptée comme sa balise
// « {{tenant.name}} », un retour à la ligne pour 1. Une frappe ou un collage qui dépasserait le plafond est refusé à la
// frappe (la transaction n'est pas appliquée) ; ce qui raccourcit le texte passe toujours.
import { Extension } from "@tiptap/core";
import { Plugin, PluginKey } from "@tiptap/pm/state";
import type { Node as PmNode } from "@tiptap/pm/model";

// En POINTS DE CODE, comme le serveur : NFC, NUL ôté ; jamais .length de JS (un émoji compterait 2).
// Jamais moins que RichText::Document (kn-m1, Axionyx 09/12 08:54Z) : U+0958, que NFC décompose en deux, compte 2.
export function codePoints(text: string): number {
  return [...text.normalize("NFC").split("\u0000").join("")].length;
}

export function typedLength(doc: PmNode): number {
  let total = 0;
  doc.descendants((node) => {
    if (node.isText) total += codePoints(node.text ?? "");
    else if (node.type.name === "variable") total += codePoints(`{{${String(node.attrs.key ?? "")}}}`);
    else if (node.type.name === "hardBreak") total += 1;
    return true;
  });
  return total;
}

// onPasteRefused : un COLLAGE (ou un dépôt) refusé est signalé avec le nombre de caractères qu'il aurait fait, pour que
// l'éditeur le dise (réserve du geste de c6dc11b6, Axionyx 09h26 : un collage refusé en silence semble cassé).
// Revue de code dc-m3 : filterTransaction peut être rappelé pour la MÊME transaction (contrôles à blanc, can() de TipTap,
// autre greffon qui la refiltre) ; le signalement est donc posé une seule fois par transaction refusée.
export function charLimit(max: number, onPasteRefused?: (count: number) => void) {
  const signalled = new WeakSet<object>();
  return Extension.create({
    name: "seuilCharLimit",
    addProseMirrorPlugins() {
      return [
        new Plugin({
          key: new PluginKey("seuilCharLimit"),
          filterTransaction: (tr, state) => {
            if (!tr.docChanged) return true;
            const next = typedLength(tr.doc);
            if (next <= max || next <= typedLength(state.doc)) return true;
            const event = tr.getMeta("uiEvent");
            if ((event === "paste" || event === "drop") && !signalled.has(tr)) {
              signalled.add(tr);
              onPasteRefused?.(next);
            }
            return false;
          },
        }),
      ];
    },
  });
}
