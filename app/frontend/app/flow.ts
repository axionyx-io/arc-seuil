// Parcours d'un type de visiteur (ADM-04) : mêmes règles que VisitorType#flow_valid côté serveur.
export function validFlow(flow: readonly string[], screens: readonly string[]): boolean {
  return (
    flow.length >= 2 &&
    flow.every((s) => screens.includes(s)) &&
    new Set(flow).size === flow.length &&
    flow[0] === "identity" &&
    flow.includes("host") &&
    flow[flow.length - 1] === "summary"
  );
}
// Déplace un écran d'un cran ; l'identité reste en tête et le récapitulatif à la fin.
// Identité (en tête) et récapitulatif (à la fin) sont fixes : seuls les écrans entre les deux se déplacent, entre eux.
export function canMoveScreen(flow: readonly string[], index: number, delta: -1 | 1): boolean {
  const target = index + delta;
  return !(target <= 0 || target >= flow.length - 1 || index <= 0 || index >= flow.length - 1);
}
export function moveScreen(flow: readonly string[], index: number, delta: -1 | 1): string[] {
  const target = index + delta;
  const next = [...flow];
  if (!canMoveScreen(flow, index, delta)) return next;
  [next[index], next[target]] = [next[target], next[index]];
  return next;
}
// Active ou retire un écran facultatif, inséré avant le récapitulatif ; identité, hôte et récapitulatif restent.
export function toggleScreen(flow: readonly string[], screen: string): string[] {
  if (["identity", "host", "summary"].includes(screen)) return [...flow];
  if (flow.includes(screen)) return flow.filter((s) => s !== screen);
  return [...flow.slice(0, -1), screen, flow[flow.length - 1]];
}
