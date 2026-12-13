// Amène un élément en haut de la fenêtre SOUS tout ce qui y est collé (bandeau de démonstration, barre du haut, ou tout
// autre élément fixe ou collant de la coquille), hauteur MESURÉE à l'exécution et jamais supposée : la démo e33b6b0e
// posait le message de refus sous la barre, le bandeau « DÉMONSTRATION » de 32 px n'étant pas compté (relecture2,
// 08/12 15h03). La même mesure tient à jour --sticky-top (trackStickyTop) : scroll-padding-top de la page (validation
// native, ancres, « Aller au contenu », scrollIntoView) et haut des rubans collants (relecture2 et Axionyx, 15h10).

// Bas de la pile d'éléments fixes ou collants de la COQUILLE (hors <main> : un ruban collant du contenu ne compte pas)
// posés en haut de la fenêtre ; avec `target`, au-dessus de sa colonne seulement.
export function stickyTopInset(target?: Element): number {
  const column = target?.getBoundingClientRect();
  const covers: DOMRect[] = [];
  for (const element of document.body.querySelectorAll<HTMLElement>("*")) {
    if (target && (element === target || element.contains(target))) continue;
    if (element.closest("main")) continue;
    const position = getComputedStyle(element).position;
    if (position !== "fixed" && position !== "sticky") continue;
    const box = element.getBoundingClientRect();
    if (box.width === 0 || box.height === 0 || box.height > innerHeight / 2) continue;
    if (column && (box.right <= column.left || box.left >= column.right)) continue;
    covers.push(box);
  }
  // Pile en partant du haut : un élément compte s'il commence au bas de ce qui est déjà compté (bandeau puis barre).
  covers.sort((a, b) => a.top - b.top);
  let inset = 0;
  for (const box of covers) if (box.top <= inset + 1 && box.bottom > inset) inset = box.bottom;
  return inset;
}

function scrollParent(element: Element): Element | null {
  for (let node = element.parentElement; node && node !== document.body; node = node.parentElement) {
    const overflow = getComputedStyle(node).overflowY;
    if ((overflow === "auto" || overflow === "scroll") && node.scrollHeight > node.clientHeight) return node;
  }
  return null;
}

export function scrollBelowSticky(target: Element, gap = 16): void {
  target.scrollIntoView({ block: "start" });
  const delta = target.getBoundingClientRect().top - (stickyTopInset(target) + gap);
  if (Math.abs(delta) < 1) return;
  const parent = scrollParent(target);
  if (parent) parent.scrollBy(0, delta);
  else window.scrollBy(0, delta);
}

// Bas de la fenêtre couvert par ce qui y est collé hors de <main> (barre d'onglets du téléphone), MESURÉ.
export function stickyBottomInset(): number {
  let inset = 0;
  for (const element of document.body.querySelectorAll<HTMLElement>("*")) {
    if (element.closest("main")) continue;
    if (getComputedStyle(element).position !== "fixed") continue;
    const box = element.getBoundingClientRect();
    if (box.width === 0 || box.height === 0 || box.height > innerHeight / 2) continue;
    if (box.bottom >= innerHeight - 1 && box.top < innerHeight)
      inset = Math.max(inset, innerHeight - box.top);
  }
  return inset;
}

// Message posé SOUS le bouton qui l'a fait naître (Studio › Apparence) : amené au-dessus de la barre du bas s'il est
// dessous ou hors de la fenêtre, sous la barre du haut s'il est au-dessus (regeste ba07fed1 de relecture2, 390 px : refus
// caché sous la barre d'onglets).
export function revealAboveBottom(target: Element, gap = 16): void {
  const box = target.getBoundingClientRect();
  const bottom = innerHeight - stickyBottomInset() - gap;
  if (box.top < stickyTopInset(target)) return scrollBelowSticky(target, gap);
  if (box.bottom <= bottom) return;
  const parent = scrollParent(target);
  if (parent) parent.scrollBy(0, box.bottom - bottom);
  else window.scrollBy(0, box.bottom - bottom);
}

// --sticky-top sur <html>, remesuré quand la coquille change de taille (barre sur deux lignes, langue, fenêtre). Écrit
// par le CSSOM (setProperty), permis par la CSP sans style en ligne.
export function trackStickyTop(): { refresh: () => void; stop: () => void } {
  const watched = new Set<Element>();
  // Une mesure par image au plus (revue Axionyx sp-m1) : redimensionnements en rafale regroupés.
  let frame = 0;
  const schedule = () => {
    if (!frame)
      frame = requestAnimationFrame(() => {
        frame = 0;
        update();
      });
  };
  const observer = new ResizeObserver(schedule);
  function update() {
    // La barre peut naître après le montage (écran de connexion → coquille) : observée dès qu'elle existe.
    for (const element of document.querySelectorAll(".seuil-demo-banner, .topbar"))
      if (!watched.has(element)) {
        watched.add(element);
        observer.observe(element);
      }
    document.documentElement.style.setProperty("--sticky-top", `${Math.round(stickyTopInset())}px`);
  }
  window.addEventListener("resize", schedule);
  update();
  return {
    refresh: schedule,
    stop: () => {
      cancelAnimationFrame(frame);
      observer.disconnect();
      window.removeEventListener("resize", schedule);
    },
  };
}

// Le groupe d'un champ : son libellé (<label for>) et lui, dans leur plus proche ancêtre commun ; le champ seul s'il n'a
// pas de libellé ou si ce groupe est plus haut que la moitié de la fenêtre.
function fieldGroup(control: HTMLElement): HTMLElement {
  const label = (control as HTMLInputElement).labels?.[0];
  if (!label || label.contains(control)) return label ?? control;
  let group: HTMLElement | null = label.parentElement;
  while (group && !group.contains(control)) group = group.parentElement;
  return group && group.getBoundingClientRect().height <= innerHeight / 2 ? group : control;
}

// Validation native (champ obligatoire vide…) : le navigateur amène le PREMIER champ invalide à sa façon (WebKit 2359 le
// pose au bord haut, libellé sous la barre : regeste 70ece389, relecture2 16h13). Une fois son défilement fait, le
// groupe libellé + champ est posé sous ce qui est collé en haut, mesuré, sans dépendre d'aucune marge CSS.
export function trackInvalidFields(): () => void {
  let pending = false;
  const onInvalid = (event: Event) => {
    if (pending) return; // premier champ invalide seulement (un événement par champ, dans l'ordre du formulaire)
    const control = event.target as HTMLElement;
    pending = true;
    // Le navigateur envoie tous les « invalid » d'un envoi d'un seul passage : le drapeau retombe juste après (micro-tâche),
    // sans attendre d'image (revue Axionyx ic-m1 : onglet masqué, images arrêtées, drapeau resté levé).
    queueMicrotask(() => {
      pending = false;
    });
    requestAnimationFrame(() =>
      requestAnimationFrame(() => {
        if (document.activeElement === control) scrollBelowSticky(fieldGroup(control));
      }),
    );
  };
  document.addEventListener("invalid", onInvalid, true);
  return () => document.removeEventListener("invalid", onInvalid, true);
}
