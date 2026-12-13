// Glisser-déposer de la mise en page (point 17, CDC E2 : « comme un wix … drag and drop ») : un bloc se déplace d'une
// PLACE à une autre, dans une zone du gabarit (colonne/bandeau, zone principale, pied), jamais au pixel près (le rendu
// reste juste en paysage, en portrait, au zoom et au clavier virtuel). Fonctions pures, partagées par la tablette simulée
// (dépôt au doigt ou à la souris) et l'onglet Apparence (alternative au clavier).
import type { ZoneName } from "@/kiosk/layout/layout";

export const ZONE_ORDER: ZoneName[] = ["aside", "main", "footer"];
// Plafonds par zone : les mêmes que le serveur (KioskLayoutDocument::ZONE_MAX), qui refuse de toute façon au-delà.
export const ZONE_MAX: Record<ZoneName, number> = { aside: 4, main: 8, footer: 3 };

export type Zones = Partial<Record<ZoneName, string[]>>;

export function zoneOf(zones: Zones, id: string): ZoneName | null {
  return ZONE_ORDER.find((zone) => (zones[zone] ?? []).includes(id)) ?? null;
}

// Peut-on déposer `id` dans `to` ? Non si la zone est pleine (sauf déplacement dans la même zone) ou si le bloc est absent.
export function canDrop(zones: Zones, id: string, to: ZoneName): boolean {
  const from = zoneOf(zones, id);
  if (!from) return false;
  return from === to || (zones[to] ?? []).length < ZONE_MAX[to];
}

// Nouvelles zones avec `id` à la place `index` de `to` (index compté SANS le bloc déplacé), ou null : dépôt refusé ou
// sans effet. Aucun bloc n'est jamais retiré ni dupliqué : un bloc obligatoire reste toujours dans l'écran.
export function moveBlock(zones: Zones, id: string, to: ZoneName, index: number): Zones | null {
  const from = zoneOf(zones, id);
  if (!from || !canDrop(zones, id, to)) return null;
  const next: Zones = Object.fromEntries(ZONE_ORDER.map((zone) => [zone, [...(zones[zone] ?? [])]]));
  const source = next[from]!;
  const position = source.indexOf(id);
  source.splice(position, 1);
  const target = next[to]!;
  const place = Math.max(0, Math.min(index, target.length));
  if (from === to && place === position) return null;
  target.splice(place, 0, id);
  return next;
}

// Alternative au clavier : une place plus haut (-1) ou plus bas (+1) ; au bord d'une zone, le bloc passe à la fin de la
// zone précédente ou au début de la suivante (si elle a de la place).
export function stepBlock(zones: Zones, id: string, direction: -1 | 1): Zones | null {
  const from = zoneOf(zones, id);
  if (!from) return null;
  const list = zones[from] ?? [];
  const position = list.indexOf(id);
  const place = position + direction;
  if (place >= 0 && place < list.length) return moveBlock(zones, id, from, place);
  const neighbour = ZONE_ORDER[ZONE_ORDER.indexOf(from) + direction];
  if (!neighbour) return null;
  return moveBlock(zones, id, neighbour, direction === 1 ? 0 : (zones[neighbour] ?? []).length);
}
