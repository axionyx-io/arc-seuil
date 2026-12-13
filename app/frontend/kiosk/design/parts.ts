// Applicateurs de parts (V2-17/18, contrat du jumeau et de la publication §5) : chaque lot déclare comment SA part
// brouillon modifie l'entité affichée par la tablette. Le jumeau du Studio les applique au brouillon reçu du
// back-office ; aucune donnée n'est écrite (page d'aperçu, écritures annulées par le serveur).
import type { KioskTenant } from "@/kiosk/types";

export type DesignPartApplicator = (tenant: KioskTenant, part: unknown) => KioskTenant;

const applicators = new Map<string, DesignPartApplicator>();

export function registerDesignPart(key: string, apply: DesignPartApplicator): void {
  applicators.set(key, apply);
}

export function registeredDesignParts(): string[] {
  return [...applicators.keys()];
}

// Entité affichée = entité servie (publiée ou lue en direct), puis chaque part brouillon connue appliquée dans
// l'ordre reçu. Une part sans applicateur est ignorée (lot pas encore branché) : signalée par `unknown`.
export function applyDesignParts(
  tenant: KioskTenant,
  parts: Record<string, unknown>,
): { tenant: KioskTenant; unknown: string[] } {
  const unknown: string[] = [];
  let shown = tenant;
  for (const [key, part] of Object.entries(parts)) {
    const apply = applicators.get(key);
    if (apply) shown = apply(shown, part);
    else unknown.push(key);
  }
  return { tenant: shown, unknown };
}
