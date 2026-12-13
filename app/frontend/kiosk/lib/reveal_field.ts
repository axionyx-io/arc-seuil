// Bloc d'un champ (libellé, champ, ligne d'aide ou d'erreur) ramené ENTIER dans la partie visible de ce qui défile, au
// focus (clavier ou doigt), entre le haut visible de la carte et le haut du pied collé (réel de la revue de code du 12/12, WebKit
// 1024 × 768 : l'aide sous E-mail et Téléphone passait sous le pied). Le défilement natif du moteur ne montre que le
// champ, et chaque moteur l'arrête à sa façon : ici la géométrie est mesurée, la même partout.
// Branché UNE fois, sur le cadre commun (KioskFrame, @focusin) : tout écran du kiosque qui a un champ en profite, y compris
// un écran à venir (réel de la revue de code du 12/12 sur a24b51ec : « Complétez », WebKit et Firefox 1024 × 768, Téléphone coupé de
// 7,8 px au Tab, le recentrage n'était branché que sur la fiche du « déjà venu·e »).

/** Contrôles de saisie concernés (un bouton garde le défilement natif). */
const FIELD_CONTROLS = "input:not([type=hidden]), select, textarea";
/** Bloc d'un champ : libellé, champ, aide ou erreur. */
const FIELD_BLOCKS = ".kiosk-field, .field, .kiosk-check";
/** Pied collé d'une carte (ses boutons restent à l'écran) : le bloc revient au-dessus. */
const FOOT = "[data-reveal-foot]";

/** Décalage de défilement (px, positif = vers le bas) qui place [top, bottom] dans [viewTop + gap, viewBottom - gap] ;
 *  un bloc plus haut que la place disponible est aligné en haut (libellé visible). 0 si le bloc est déjà visible. */
export function revealDelta(
  top: number,
  bottom: number,
  viewTop: number,
  viewBottom: number,
  gap = 8,
): number {
  if (top < viewTop + gap || bottom - top > viewBottom - viewTop - 2 * gap) return top - (viewTop + gap);
  if (bottom > viewBottom - gap) return bottom - (viewBottom - gap);
  return 0;
}

/** Partie visible (coordonnées de la fenêtre) de `el` : fenêtre, puis chaque ancêtre qui rogne ou défile (sa boîte de
 *  contenu, sans bordure ni barre de défilement), puis le haut du pied collé. Même mesure que le relevé de la revue de code. */
export function visibleArea(el: Element, foot: Element | null): { top: number; bottom: number } {
  let top = 0;
  let bottom = window.innerHeight;
  for (let p = el.parentElement; p; p = p.parentElement) {
    const s = getComputedStyle(p);
    if (s.display === "contents" || s.overflowY === "visible") continue;
    if (p === document.documentElement || p === document.body) continue;
    const r = p.getBoundingClientRect();
    top = Math.max(top, r.top + p.clientTop);
    bottom = Math.min(bottom, r.top + p.clientTop + p.clientHeight);
  }
  if (foot && getComputedStyle(foot).position === "sticky")
    bottom = Math.min(bottom, foot.getBoundingClientRect().top);
  return { top, bottom };
}

/** Ancêtres qui peuvent défiler, du plus proche au plus lointain, puis la page. */
function scrollers(el: Element): Element[] {
  const list: Element[] = [];
  for (let p = el.parentElement; p; p = p.parentElement) {
    if (p === document.documentElement || p === document.body) break;
    const oy = getComputedStyle(p).overflowY;
    if ((oy === "auto" || oy === "scroll") && p.scrollHeight > p.clientHeight + 1) list.push(p);
  }
  list.push(document.scrollingElement ?? document.documentElement);
  return list;
}

/** Pied collé du formulaire du champ, s'il en a un. */
export function footOf(target: Element): Element | null {
  return target.closest("form")?.querySelector(FOOT) ?? null;
}

/** Ramène le bloc du champ `target` (bloc qui le contient, sinon le champ seul) dans la partie visible, au-dessus de
 *  `foot` s'il est collé : le défilant le plus proche d'abord, le suivant s'il est déjà au bout. */
export function revealFieldBlock(target: Element, foot: Element | null = footOf(target), gap = 8): void {
  if (!target.matches(FIELD_CONTROLS) || (foot && foot.contains(target))) return;
  const block = target.closest(FIELD_BLOCKS) ?? target;
  for (const scroller of scrollers(block)) {
    const view = visibleArea(block, foot);
    const b = block.getBoundingClientRect();
    const delta = Math.round(revealDelta(b.top, b.bottom, view.top, view.bottom, gap));
    if (delta === 0) return;
    if (scroller === document.scrollingElement || scroller === document.documentElement)
      window.scrollBy({ top: delta, behavior: "instant" });
    else scroller.scrollBy({ top: delta, behavior: "instant" });
  }
}

/** Au focus : après le défilement natif du moteur (deux images), jamais à sa place. */
export function revealOnFocus(event: FocusEvent): void {
  const target = event.target;
  if (!(target instanceof Element) || !target.matches(FIELD_CONTROLS)) return;
  requestAnimationFrame(() => requestAnimationFrame(() => revealFieldBlock(target)));
}
