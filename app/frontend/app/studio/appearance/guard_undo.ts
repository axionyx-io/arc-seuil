// Annulation automatique d'un déplacement (point 17, P5, revue ar-M1) : après chaque rendu, la tablette simulée envoie
// les garde-fous MESURÉS (kiosk/design/guards.ts) et la disposition qu'elle montre. Un déplacement est jugé sur le rendu
// qui le montre seulement ; il est annulé s'il fait apparaître un problème bloquant (obligatoire absent ou coupé, cible
// < 44 px) qui n'existait pas avant lui. Sans rapport conforme sous 2 s, il est annulé aussi (AppearanceTab, ar-m4). Fonctions pures, partagées par AppearanceTab et ses tests.
import { ZONE_ORDER, type Zones } from "@/kiosk/layout/move";

export interface Problem {
  code: string;
  block?: string;
  zone?: string;
}
export const BREAKING = ["required_missing", "required_clipped", "target_small"];
export const problemKey = (p: Problem) => `${p.code}:${p.block ?? ""}`;
export const sameZones = (a: Zones, b: Zones) =>
  ZONE_ORDER.every((zone) => (a[zone] ?? []).join(",") === (b[zone] ?? []).join(","));

export type Verdict = "wait" | "keep" | "undo";

// Rendu mesuré par la tablette simulée : disposition montrée et numéro du brouillon rendu (revue ar-M1 bis).
export interface Report {
  zones: Zones;
  render: number;
}

// pending : rendu attendu après le déplacement en cours (null : aucun déplacement à juger). Un rapport d'un rendu
// ANTÉRIEUR (numéro plus petit) est ignoré même si sa disposition est la même : la mesure dépend aussi de la densité.
export function judge(
  problems: Problem[],
  report: Report,
  pending: Report | null,
  baseline: Set<string>,
): { verdict: Verdict; breaking: Problem[] } {
  const breaking = problems.filter((p) => BREAKING.includes(p.code));
  if (!pending) return { verdict: "keep", breaking };
  if (report.render < pending.render || !sameZones(report.zones, pending.zones))
    return { verdict: "wait", breaking };
  const fresh = breaking.filter((p) => !baseline.has(problemKey(p)));
  return { verdict: fresh.length ? "undo" : "keep", breaking };
}
