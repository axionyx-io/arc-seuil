// Exigences couvertes : V2-14, V2-17 — la tablette simulée joue le BROUILLON du parcours poussé par l'onglet Parcours :
// la part « journeys » remplace le parcours des types cités, et seulement d'eux.
import { describe, expect, it } from "vitest";
import { applyDesignParts, registeredDesignParts } from "@/kiosk/design/parts";
import "@/kiosk/design/journeys_part";
import type { KioskTenant } from "@/kiosk/types";
import type { JourneyDocument } from "@/lib/journey";

const doc = (step: string): JourneyDocument => ({
  version: 1,
  nodes: [
    { id: "start", kind: "start" },
    { id: step, kind: "step", step },
    { id: "end", kind: "end" },
  ],
  edges: [
    { from: "start", to: step },
    { from: step, to: "end" },
  ],
});

describe("part « journeys » du jumeau", () => {
  it("est déclarée et remplace le parcours du seul type cité", () => {
    expect(registeredDesignParts()).toContain("journeys");
    const tenant = {
      visitor_types: [
        { public_id: "a", journey: doc("identity") },
        { public_id: "b", journey: doc("identity") },
      ],
    } as unknown as KioskTenant;
    const { tenant: shown, unknown } = applyDesignParts(tenant, { journeys: { types: { a: doc("photo") } } });
    expect(unknown).toEqual([]);
    const types = (shown as unknown as { visitor_types: { public_id: string; journey: JourneyDocument }[] })
      .visitor_types;
    expect(types[0].journey).toEqual(doc("photo"));
    expect(types[1].journey).toEqual(doc("identity"));
  });
});
