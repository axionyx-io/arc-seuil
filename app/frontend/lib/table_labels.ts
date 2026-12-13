// Tableaux du back-office au téléphone (refonte visuelle du 27/11) : chaque ligne devient une carte de deux colonnes ;
// sans l'en-tête, une valeur (« 1 », « 20:00 ») ne dit plus à quelle colonne elle appartient. Chaque cellule reçoit le
// titre de sa colonne (data-label, lu par la feuille ui.css sous 40rem). Les tableaux sont rendus par Vue : un
// observateur reprend chaque changement du DOM, sans toucher aux écrans un par un.
export function labelCells(root: ParentNode): number {
  let labelled = 0;
  root.querySelectorAll<HTMLTableElement>("table.table").forEach((table) => {
    const heads = Array.from(table.querySelectorAll("thead th")).map((th) => (th.textContent ?? "").trim());
    if (heads.length === 0) return;
    table.querySelectorAll<HTMLTableRowElement>("tbody tr").forEach((row) => {
      let column = 0;
      Array.from(row.cells).forEach((cell) => {
        const label = heads[column] ?? "";
        if (label && cell.dataset.label !== label) {
          cell.dataset.label = label;
          labelled += 1;
        }
        column += cell.colSpan || 1;
      });
    });
  });
  return labelled;
}

// Noms, dates, heures et sites coupés sur deux lignes (ordre d'Axionyx du 28/11 : « Marc / Roux »,
// « 28 nov. / 2026 », « Combe- / Aubert ») : une cellule courte (28 caractères au plus, sans bouton ni champ) ne se coupe
// pas ; dans une cellule plus longue, chaque élément court (nom, « (entreprise) ») reste d'un bloc et c'est entre eux
// que la ligne se coupe. Classes lues par backoffice.css.
export const SHORT_TEXT = 28;
const INTERACTIVE = "button, input, select, textarea, .button";
export function markShortCells(root: ParentNode): number {
  let marked = 0;
  root.querySelectorAll<HTMLTableCellElement>("table.table tbody td").forEach((cell) => {
    if (cell.querySelector(INTERACTIVE)) return;
    const text = (cell.textContent ?? "").replace(/\s+/g, " ").trim();
    const short = text.length > 0 && text.length <= SHORT_TEXT;
    if (cell.classList.contains("cell-short") !== short) {
      cell.classList.toggle("cell-short", short);
      marked += 1;
    }
    if (short) return;
    cell.querySelectorAll<HTMLElement>("span, strong, small, time, a").forEach((part) => {
      const own = (part.textContent ?? "").replace(/\s+/g, " ").trim();
      const keep = own.length > 0 && own.length <= SHORT_TEXT;
      if (part.classList.contains("cell-part") !== keep) {
        part.classList.toggle("cell-part", keep);
        marked += 1;
      }
    });
  });
  return marked;
}

export function watchTableLabels(root: HTMLElement = document.body): () => void {
  let scheduled = false;
  const run = () => {
    scheduled = false;
    labelCells(root);
    markShortCells(root);
  };
  const observer = new MutationObserver(() => {
    if (scheduled) return;
    scheduled = true;
    requestAnimationFrame(run);
  });
  // Les classes posées ici ne relancent pas l'observateur (attributs non observés).
  observer.observe(root, { childList: true, subtree: true, characterData: true });
  run();
  return () => observer.disconnect();
}
