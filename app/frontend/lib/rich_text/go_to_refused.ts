import { nextTick } from "vue";
import { scrollBelowSticky, stickyBottomInset } from "@/lib/scroll_below_sticky";

// Champ riche refusé par le serveur amené à l'écran (V2 point 15), partagé par la fiche du site et l'onglet « Textes » du
// Studio (démo 272f0f55, relecture2 17h42 : le Studio ne disait que « non enregistré »). `name` est le nom du
// RichTranslationsField (ids `${name}-tab-<langue>`, `${name}-error`, data-testid `rich-${name}`).
// Réserve (a) du geste du 08/12 08h53 : onglet de la langue refusée, focus dans l'éditeur, message amené à l'écran.
// Revue gt-m2 (revue de code 34e35619, lot après livraison 09/12) : le curseur n'est ramené au DÉBUT que pour un texte TROP LONG
// (`caretToStart`, décision du point 15) ; pour un autre refus il reste où l'utilisateur l'avait laissé.
export async function goToRefusedField(
  name: string,
  locale?: string | null,
  caretToStart = true,
): Promise<void> {
  if (locale) document.getElementById(`${name}-tab-${locale}`)?.click();
  // L'éditeur de la langue est remonté par le changement d'onglet (Tiptap crée sa surface au montage) : on attend qu'il
  // soit là, quelques images au plus, avant de défiler et de donner le focus.
  const selector = `[data-testid='rich-${name}'] .ProseMirror[contenteditable='true']`;
  let editor: HTMLElement | null = null;
  for (let frame = 0; frame < 30 && !editor?.isConnected; frame += 1) {
    await nextTick();
    await new Promise<void>((resolve) => requestAnimationFrame(() => resolve()));
    editor = document.querySelector<HTMLElement>(selector);
  }
  // Focus D'ABORD, sans défilement, PUIS curseur au DÉBUT : WebKit calait la vue sur le curseur laissé en fin de texte
  // (import trop long) et le message partait au-dessus de l'écran (regeste 01befd21, 08/12 09h40). La sélection est posée
  // éditeur FOCALISÉ : posée avant, le navigateur rendait au focus sa sélection d'avant (la fin) et ProseMirror la
  // reprenait (regeste 835d6e0e, 09h59 : curseur 3194/3194). Le focus de Tiptap (commands.focus) n'est pas employé : il
  // est différé d'une image et passerait après le défilement.
  editor?.focus({ preventScroll: true });
  if (caretToStart)
    (editor as (HTMLElement & { editor?: CursorEditor }) | null)?.editor?.commands.setTextSelection(0);
  // PUIS le MESSAGE (au-dessus de l'éditeur) est amené en haut de l'écran, une fois ProseMirror calé sur la sélection
  // (deux images) : un champ plus haut que l'écran laissait sinon le message hors de vue (geste combiné du 08/12 09h11).
  await new Promise<void>((resolve) => requestAnimationFrame(() => requestAnimationFrame(() => resolve())));
  // Sous TOUT ce qui est collé en haut, mesuré (bandeau de démonstration compris : démo e33b6b0e, relecture2 15h03).
  // Limite bs-m3 levée (lot du 11/12, item 13) : c'est le CHAMP, légende en tête, qui est posé sous la barre ; légende,
  // langues et message (au-dessus de l'éditeur) se lisent ensemble. Si ce haut du champ ne tient pas dans la fenêtre
  // (fenêtre basse, message long), le message seul est posé sous la barre, comme avant : il nomme le champ.
  const message = document.getElementById(`${name}-error`) ?? editor;
  const field = document.querySelector<HTMLElement>(`[data-testid='rich-${name}']`);
  // Nom du champ : la légende du fieldset (RichTranslationsField, dans le champ) ou le <label> posé juste AVANT lui
  // (objet des e-mails) ; c'est par lui que commence ce qui est amené.
  const before = field?.previousElementSibling;
  const top = before instanceof HTMLLabelElement ? before : field;
  if (top) {
    scrollBelowSticky(top);
    if (!message || message.getBoundingClientRect().bottom <= innerHeight - stickyBottomInset()) return;
  }
  if (message) scrollBelowSticky(message);
}
type CursorEditor = { commands: { setTextSelection: (position: number) => boolean } };
