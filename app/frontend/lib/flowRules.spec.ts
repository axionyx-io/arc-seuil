// Exigences couvertes : ADM-14 (l'écran suivant dépend d'une réponse).
import { describe, expect, it } from "vitest";
import { activeFlow } from "@/lib/flowRules";

const flow = ["identity", "host", "form", "policy", "tasks", "summary"];
const rules = [
  { skip: "policy", field: "accompanied", equals: true },
  { skip: "tasks", field: "work", equals: "visit_only" },
];

describe("activeFlow (ADM-14)", () => {
  it("saute l'écran quand la réponse vaut la valeur de la règle", () => {
    expect(activeFlow(flow, rules, { accompanied: true, work: "visit_only" })).toEqual([
      "identity",
      "host",
      "form",
      "summary",
    ]);
  });
  it("garde l'écran pour une autre réponse, une réponse absente ou sans règle", () => {
    expect(activeFlow(flow, rules, { accompanied: false, work: "repair" })).toEqual(flow);
    expect(activeFlow(flow, rules, {})).toEqual(flow);
    expect(activeFlow(flow, undefined, { accompanied: true })).toEqual(flow);
  });
  it("ne confond pas le texte « true » et le oui d'une case à cocher", () => {
    expect(activeFlow(flow, rules, { accompanied: "true" })).toEqual(flow);
  });
});
