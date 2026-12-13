// Glisser-déposer des blocs sur la tablette simulée du Studio (point 17, CDC E2 « comme un wix … drag and drop », E3 :
// la vraie tablette est identique après Publier). Chargé avec le pont du jumeau seulement (chunk du jumeau, budget du
// bundle kiosque intact). Pointer events : au DOIGT sur iPad comme à la souris ou au stylet (touch-action: none sur les
// blocs pendant la mise en page, ui.css).
//
// Le bloc saisi suit le doigt ; seules les PLACES VALIDES s'allument : une zone du gabarit (colonne/bandeau, zone
// principale, pied) et une place entre ses blocs, jamais un pixel libre. Une zone pleine (plafonds du serveur) est
// marquée refusée. Le dépôt n'écrit rien : il demande au Studio de déplacer le bloc dans le brouillon (message « move »),
// le Studio valide (move.ts), pousse le brouillon, et la tablette simulée le rend aussitôt. Aucun bloc n'est jamais
// retiré : un bloc obligatoire (actions, langue, confidentialité) se déplace, il ne sort jamais de l'écran.
import { canDrop, type Zones } from "@/kiosk/layout/move";
import type { ZoneName } from "@/kiosk/layout/layout";

type Post = (type: string, extra?: Record<string, unknown>) => void;
interface Target {
  zone: ZoneName;
  index: number;
  valid: boolean;
}

// Distance (px de la tablette) avant que l'appui devienne un glisser : un simple toucher reste un toucher.
const THRESHOLD = 8;

export function arrangedZones(doc: Document): Zones {
  const zones: Zones = {};
  doc.querySelectorAll<HTMLElement>(".kiosk-screen--layout [data-zone]").forEach((zone) => {
    zones[zone.dataset.zone as ZoneName] = [
      ...zone.querySelectorAll<HTMLElement>(":scope > [data-block-id]"),
    ].map((block) => block.dataset.blockId ?? "");
  });
  return zones;
}

export function startArrange(win: Window, post: Post): () => void {
  const doc = win.document;
  if (!doc?.body || typeof doc.addEventListener !== "function") return () => undefined; // fenêtre sans page (tests du pont)
  let marker: HTMLElement | null = null;
  let drag: {
    pointer: number;
    block: HTMLElement;
    id: string;
    x: number;
    y: number;
    moving: boolean;
    target: Target | null;
  } | null = null;
  let suppressClick = false;

  const arranging = () => doc.body.classList.contains("kiosk--arranging");

  function ensureMarker(): HTMLElement {
    if (!marker) {
      marker = doc.createElement("div");
      marker.className = "kiosk-drop-marker";
      marker.setAttribute("aria-hidden", "true");
      doc.body.appendChild(marker);
    }
    return marker;
  }

  // Zone éclairée et sa classe : gardées tant que le doigt reste sur la même zone (revue de code gb-m1). classList.add
  // réécrit l'attribut même quand la classe y est : à chaque mouvement de pointeur, l'ajustement de KioskFrame
  // (MutationObserver sur « class ») se relançait pendant tout le glisser.
  let lit: { zone: HTMLElement; name: string } | null = null;
  function clearHighlights() {
    doc.querySelectorAll(".kiosk-zone--drop, .kiosk-zone--refused").forEach((el) => {
      el.classList.remove("kiosk-zone--drop", "kiosk-zone--refused");
    });
    lit = null;
    if (marker) marker.hidden = true;
  }
  function light(zoneEl: HTMLElement, name: string) {
    if (lit?.zone === zoneEl && lit.name === name && zoneEl.classList.contains(name)) return;
    clearHighlights();
    zoneEl.classList.add(name);
    lit = { zone: zoneEl, name };
  }

  // Place sous le doigt : la zone visée, puis le rang parmi ses blocs (axe de la zone : colonne, ou rangée pour le pied).
  function targetAt(x: number, y: number, id: string): Target | null {
    const hit = doc.elementFromPoint(x, y);
    const zoneEl = hit?.closest<HTMLElement>(".kiosk-screen--layout [data-zone]");
    if (!zoneEl) return null;
    const zone = zoneEl.dataset.zone as ZoneName;
    const row = getComputedStyle(zoneEl).flexDirection.startsWith("row");
    const blocks = [...zoneEl.querySelectorAll<HTMLElement>(":scope > [data-block-id]")].filter(
      (el) => el.dataset.blockId !== id,
    );
    let index = 0;
    for (const el of blocks) {
      const r = el.getBoundingClientRect();
      const middle = row ? r.left + r.width / 2 : r.top + r.height / 2;
      if ((row ? x : y) > middle) index += 1;
    }
    return { zone, index, valid: canDrop(arrangedZones(doc), id, zone) };
  }

  function show(target: Target | null) {
    const zoneEl =
      target && doc.querySelector<HTMLElement>(`.kiosk-screen--layout [data-zone="${target.zone}"]`);
    if (!target || !zoneEl) return clearHighlights();
    light(zoneEl, target.valid ? "kiosk-zone--drop" : "kiosk-zone--refused");
    if (!target.valid) {
      if (marker) marker.hidden = true;
      return;
    }
    // Marqueur de place (trait), posé en position fixe : jamais inséré dans les listes que Vue rend.
    const row = getComputedStyle(zoneEl).flexDirection.startsWith("row");
    const blocks = [...zoneEl.querySelectorAll<HTMLElement>(":scope > [data-block-id]")].filter(
      (el) => el !== drag?.block,
    );
    const zr = zoneEl.getBoundingClientRect();
    const before = blocks[target.index - 1]?.getBoundingClientRect();
    const after = blocks[target.index]?.getBoundingClientRect();
    const m = ensureMarker();
    m.hidden = false;
    m.dataset.axis = row ? "row" : "column";
    if (row) {
      const at = after ? after.left - 4 : before ? before.right + 4 : zr.left + zr.width / 2;
      Object.assign(m.style, {
        left: `${at - 2}px`,
        top: `${zr.top + 4}px`,
        width: "4px",
        height: `${zr.height - 8}px`,
      });
    } else {
      const at = after ? after.top - 4 : before ? before.bottom + 4 : zr.top + zr.height / 2;
      Object.assign(m.style, {
        left: `${zr.left + 8}px`,
        top: `${at - 2}px`,
        width: `${zr.width - 16}px`,
        height: "4px",
      });
    }
  }

  function end(commit: boolean) {
    if (!drag) return;
    const { block, id, target, moving } = drag;
    block.classList.remove("kiosk-block--dragging");
    block.style.removeProperty("translate");
    if (block.hasPointerCapture?.(drag.pointer)) block.releasePointerCapture(drag.pointer);
    clearHighlights();
    drag = null;
    if (!moving) return;
    suppressClick = true;
    if (commit && target?.valid) post("move", { block: id, zone: target.zone, index: target.index });
    else if (commit && target && !target.valid) post("move_refused", { block: id, zone: target.zone });
  }

  const onDown = (event: PointerEvent) => {
    if (!arranging() || drag || (event.pointerType === "mouse" && event.button !== 0)) return;
    const block = (event.target as Element | null)?.closest<HTMLElement>(
      ".kiosk-screen--layout [data-block-id]",
    );
    if (!block) return;
    event.preventDefault();
    drag = {
      pointer: event.pointerId,
      block,
      id: block.dataset.blockId ?? "",
      x: event.clientX,
      y: event.clientY,
      moving: false,
      target: null,
    };
    try {
      block.setPointerCapture?.(event.pointerId); // le doigt peut sortir du bloc sans perdre le glisser
    } catch {
      // pointeur déjà relâché (ou évènement sans pointeur actif) : le glisser suit quand même par le document
    }
  };
  const onMove = (event: PointerEvent) => {
    if (!drag || event.pointerId !== drag.pointer) return;
    const dx = event.clientX - drag.x;
    const dy = event.clientY - drag.y;
    if (!drag.moving && Math.hypot(dx, dy) < THRESHOLD) return;
    if (!drag.moving) {
      drag.moving = true;
      drag.block.classList.add("kiosk-block--dragging"); // pointer-events: none : la cible se lit sous le bloc
    }
    event.preventDefault();
    drag.block.style.setProperty("translate", `${dx}px ${dy}px`);
    drag.target = targetAt(event.clientX, event.clientY, drag.id);
    show(drag.target);
  };
  const onUp = (event: PointerEvent) => {
    if (drag && event.pointerId === drag.pointer) end(true);
  };
  const onCancel = (event: PointerEvent) => {
    if (drag && event.pointerId === drag.pointer) end(false);
  };
  const onKey = (event: KeyboardEvent) => {
    if (event.key === "Escape" && drag) end(false);
  };
  // Le toucher qui termine un glisser n'active rien en dessous (bouton, lien de confidentialité).
  const onClick = (event: MouseEvent) => {
    if (!suppressClick) return;
    suppressClick = false;
    event.preventDefault();
    event.stopPropagation();
  };

  doc.addEventListener("pointerdown", onDown, { passive: false });
  doc.addEventListener("pointermove", onMove, { passive: false });
  doc.addEventListener("pointerup", onUp);
  doc.addEventListener("pointercancel", onCancel);
  doc.addEventListener("keydown", onKey);
  doc.addEventListener("click", onClick, true);
  return () => {
    end(false);
    doc.removeEventListener("pointerdown", onDown);
    doc.removeEventListener("pointermove", onMove);
    doc.removeEventListener("pointerup", onUp);
    doc.removeEventListener("pointercancel", onCancel);
    doc.removeEventListener("keydown", onKey);
    doc.removeEventListener("click", onClick, true);
    marker?.remove();
    doc.body.classList.remove("kiosk--arranging");
  };
}
