import { describe, expect, it } from "vitest";
import { moveLabelField, toggleLabelField } from "./label";

// REC-10 : ordre et choix des champs de l'étiquette.
describe("modèle d'étiquette", () => {
  it("déplace un champ sans sortir de la liste", () => {
    expect(moveLabelField(["tenant", "name", "host"], 1, -1)).toEqual(["name", "tenant", "host"]);
    expect(moveLabelField(["tenant", "name"], 0, -1)).toEqual(["tenant", "name"]);
    expect(moveLabelField(["tenant", "name"], 1, 1)).toEqual(["tenant", "name"]);
  });
  it("ajoute un champ coché à la fin, en retire un décoché, et en garde toujours un", () => {
    expect(toggleLabelField(["name"], "photo")).toEqual(["name", "photo"]);
    expect(toggleLabelField(["name", "photo"], "name")).toEqual(["photo"]);
    expect(toggleLabelField(["name"], "name")).toEqual(["name"]);
  });
});
