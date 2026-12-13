// Part « journeys » du jumeau (V2-14, contrat du jumeau et de la publication §5) : le brouillon poussé par l'onglet
// « Parcours » du Studio ({ types: { <public_id du type>: document journey v1 } }) remplace le parcours servi de ces
// types ; la tablette simulée le joue avec le même pathFor que la vraie. Chargé avec le pont, à la demande (budget du
// bundle kiosque intact).
import type { JourneyDocument } from "@/lib/journey";
import { registerDesignPart } from "@/kiosk/design/parts";

export function applyJourneysPart<
  T extends { visitor_types?: { public_id: string; journey?: JourneyDocument }[] },
>(tenant: T, part: unknown): T {
  const types = (part as { types?: Record<string, JourneyDocument> } | null)?.types;
  if (!types || typeof types !== "object" || !tenant.visitor_types) return tenant;
  return {
    ...tenant,
    visitor_types: tenant.visitor_types.map((type) =>
      types[type.public_id] ? { ...type, journey: types[type.public_id] } : type,
    ),
  };
}

registerDesignPart("journeys", applyJourneysPart);
