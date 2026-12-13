import { describe, expect, it } from "vitest";
import { formatInZone } from "@/lib/datetime";

describe("formatInZone", () => {
  it("affiche l'heure du site, quel que soit le fuseau du navigateur", () => {
    expect(formatInZone("2026-10-25T09:00:00Z", "fr", "Europe/Zurich")).toContain("10:00");
    expect(formatInZone("2026-10-24T08:00:00Z", "fr", "Europe/Zurich")).toContain("10:00"); // heure d'été
    expect(formatInZone("2026-10-25T09:00:00Z", "en", "UTC")).toContain("09:00");
  });
});
