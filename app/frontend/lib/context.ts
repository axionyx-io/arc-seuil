// Contexte serveur → client : chaque coquille (kiosk, app, visit) rend un élément porteur d'un
// attribut data-context JSON. Aucune donnée personnelle n'y transite (NOT-04).
export function readContext<T>(elementId: string): T {
  const el = document.getElementById(elementId);
  if (!el) throw new Error(`élément #${elementId} introuvable`);
  const raw = el.dataset.context;
  if (!raw) throw new Error(`#${elementId} sans data-context`);
  return JSON.parse(raw) as T;
}
