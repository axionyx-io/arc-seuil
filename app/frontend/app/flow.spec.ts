import { describe, expect, it } from "vitest";
import { moveScreen, toggleScreen, validFlow } from "./flow";

const screens = ["identity", "host", "form", "policy", "photo", "summary"];

describe("parcours d'un type de visiteur (ADM-04)", () => {
  it("valide comme le serveur : écrans connus, sans doublon, identité en tête, récapitulatif à la fin", () => {
    expect(validFlow(["identity", "host", "policy", "summary"], screens)).toBe(true);
    expect(validFlow(["host", "identity", "summary"], screens)).toBe(false);
    expect(validFlow(["identity", "video", "summary"], screens)).toBe(false);
    expect(validFlow(["identity", "policy", "summary"], screens)).toBe(false); // sans hôte
    expect(validFlow(["identity", "host", "host", "summary"], screens)).toBe(false);
  });
  it("déplace un écran sans toucher aux bornes et active/retire un écran avant le récapitulatif", () => {
    expect(moveScreen(["identity", "host", "form", "summary"], 2, -1)).toEqual([
      "identity",
      "form",
      "host",
      "summary",
    ]);
    expect(moveScreen(["identity", "host", "summary"], 1, -1)).toEqual(["identity", "host", "summary"]);
    expect(toggleScreen(["identity", "host", "summary"], "policy")).toEqual([
      "identity",
      "host",
      "policy",
      "summary",
    ]);
    expect(toggleScreen(["identity", "host", "policy", "summary"], "policy")).toEqual([
      "identity",
      "host",
      "summary",
    ]);
    expect(toggleScreen(["identity", "host", "summary"], "host")).toEqual(["identity", "host", "summary"]);
    expect(toggleScreen(["identity", "summary"], "summary")).toEqual(["identity", "summary"]);
  });
});
