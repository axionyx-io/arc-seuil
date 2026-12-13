// Exigences couvertes : ADM-04, ADM-14, V2-14 — la tablette joue le même chemin que le serveur : mêmes épreuves que
// spec/models/journey/path_spec.rb (spec/fixtures/journeys/*.json).
import { describe, expect, it } from "vitest";
import { InvalidJourney, pathFor, stepsFor, type JourneyContext, type JourneyDocument } from "@/lib/journey";

interface Fixture {
  description: string;
  document: JourneyDocument;
  cases: { context: JourneyContext; path: string[]; nodes?: string[] }[];
}

const fixtures = import.meta.glob<Fixture>("../../../spec/fixtures/journeys/*.json", {
  eager: true,
  import: "default",
});

describe("pathFor", () => {
  it("lit les épreuves communes", () => {
    const names = Object.keys(fixtures).map((file) => file.split("/").pop());
    expect(names).toEqual(
      expect.arrayContaining([
        "branch_join.json",
        "facts.json",
        "legacy_rules_multiple.json",
        "legacy_visitor.json",
        "legacy_contractor.json",
        "legacy_group.json",
        "legacy_delivery.json",
        "legacy_candidate.json",
        "policy_due.json",
      ]),
    );
  });

  for (const [file, fixture] of Object.entries(fixtures)) {
    describe(file.split("/").pop()!, () => {
      fixture.cases.forEach((example, index) => {
        it(`cas ${index + 1} : ${JSON.stringify(example.context)}`, () => {
          expect(pathFor(fixture.document, example.context)).toEqual(example.path);
          if (example.nodes)
            expect(stepsFor(fixture.document, example.context).map((n) => n.id)).toEqual(example.nodes);
        });
      });
    });
  }

  it("refuse de jouer un document sans début ou qui boucle", () => {
    const looping: JourneyDocument = {
      version: 1,
      nodes: [
        { id: "start", kind: "start" },
        { id: "a", kind: "step", step: "identity" },
        { id: "b", kind: "step", step: "host" },
      ],
      edges: [
        { from: "start", to: "a" },
        { from: "a", to: "b" },
        { from: "b", to: "a" },
      ],
    };
    expect(() => pathFor(looping, {})).toThrow(/journey/);
    expect(() => pathFor({ version: 1, nodes: [], edges: [] }, {})).toThrow(/journey/);
  });

  it("remet le règlement dû avec les réglages de la première étape « policy », juste avant le récapitulatif (M1)", () => {
    const fixture = Object.entries(fixtures).find(([file]) => file.endsWith("/policy_due.json"))![1];
    const steps = stepsFor(fixture.document, { facts: { returning: true, policy_due: true } });
    expect(steps[steps.length - 2]).toEqual({
      id: "rules",
      kind: "step",
      step: "policy",
      settings: { documents: ["house_rules", "privacy"] },
    });
  });

  it("lève InvalidJourney (pas TypeError) pour un document mal formé, comme le Ruby (m3)", () => {
    const bad: unknown[] = [
      null,
      {},
      { nodes: "x", edges: [] },
      { nodes: [], edges: null },
      { nodes: [{ kind: "start" }], edges: [] },
      { nodes: ["start"], edges: [] },
      { nodes: [{ id: "start", kind: "start" }], edges: ["x"] },
    ];
    for (const document of bad) {
      expect(() => pathFor(document as JourneyDocument, {})).toThrow(InvalidJourney);
    }
  });

  it("n'emploie pas Object.hasOwn, absent des Safari antérieurs à 15.4 (m4)", () => {
    const source = Object.values(
      import.meta.glob<string>("./journey.ts", { query: "?raw", import: "default", eager: true }),
    )[0];
    expect(source).not.toMatch(/Object\.hasOwn\(/);
  });
});
