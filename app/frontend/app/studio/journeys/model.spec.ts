// Exigences couvertes : ADM-04, ADM-14, V2-14 — l'éditeur montre le document comme une ligne et le reconvertit sans
// changer aucun chemin : pour chaque épreuve commune (spec/fixtures/journeys, lues aussi par RSpec), chaque cas donne le
// même chemin avant et après l'aller-retour ligne → document.
import { describe, expect, it } from "vitest";
import { pathFor, type JourneyContext, type JourneyDocument } from "@/lib/journey";
import {
  allPaths,
  canMove,
  diffPaths,
  insert,
  move,
  paletteSteps,
  remove,
  toDocument,
  toLine,
  type Line,
} from "./model";

interface Fixture {
  document: JourneyDocument;
  cases: { context: JourneyContext; path: string[] }[];
}
const fixtures = import.meta.glob<Fixture>("../../../../../spec/fixtures/journeys/*.json", {
  eager: true,
  import: "default",
});

const S = (step: string) => ({ kind: "step" as const, id: step, step });

describe("ligne ↔ document", () => {
  it("lit toutes les épreuves communes", () => {
    expect(Object.keys(fixtures).length).toBeGreaterThanOrEqual(9);
  });
  for (const [file, fixture] of Object.entries(fixtures)) {
    it(`${file.split("/").pop()} : mêmes chemins après l'aller-retour`, () => {
      const again = toDocument(toLine(fixture.document));
      for (const example of fixture.cases) expect(pathFor(again, example.context)).toEqual(example.path);
    });
  }
});

describe("opérations", () => {
  const base: Line = [S("identity"), S("host"), S("policy"), S("summary")];

  it("insère après une station, retire, déplace sans passer l'identité ni le récapitulatif", () => {
    let line = insert(base, { after: "host" }, S("photo"));
    expect(line.map((i) => i.id)).toEqual(["identity", "host", "photo", "policy", "summary"]);
    expect(canMove(line, "photo", 1)).toBe(true);
    expect(canMove(line, "policy", 1)).toBe(false);
    expect(canMove(line, "host", -1)).toBe(false);
    line = move(line, "photo", 1);
    expect(line.map((i) => i.id)).toEqual(["identity", "host", "policy", "photo", "summary"]);
    expect(remove(line, "photo").map((i) => i.id)).toEqual(["identity", "host", "policy", "summary"]);
  });

  it("un aiguillage donne deux chemins qui se rejoignent au récapitulatif", () => {
    const line = insert(
      base,
      { after: "policy" },
      {
        kind: "branch",
        id: "heights",
        condition: { source: "answer", field: "heights" },
        lanes: [{ equals: true, items: [S("tasks")] }],
        otherwise: [],
      },
    );
    const doc = toDocument(line);
    const paths = allPaths(doc).map((p) => p.path);
    expect(paths).toEqual(
      expect.arrayContaining([
        ["identity", "host", "policy", "summary"],
        ["identity", "host", "policy", "tasks", "summary"],
      ]),
    );
    expect(paths).toHaveLength(2);
  });

  it("la palette n'offre le Formulaire qu'avec des champs personnalisés, et jamais une 2e identité", () => {
    expect(paletteSteps([], base)).not.toContain("form");
    expect(paletteSteps([{ key: "f", label: "F", kind: "boolean", options: [] }], base)).toContain("form");
    expect(paletteSteps([], base)).not.toContain("identity");
  });

  it("marque les étapes ajoutées et retirées entre chemin publié et brouillon", () => {
    expect(
      diffPaths(["identity", "host", "policy", "summary"], ["identity", "host", "photo", "summary"]),
    ).toEqual([
      { step: "identity", mark: "same" },
      { step: "host", mark: "same" },
      { step: "photo", mark: "added" },
      { step: "policy", mark: "removed" },
      { step: "summary", mark: "same" },
    ]);
  });
});
