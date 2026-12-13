// Exigences couvertes : V2-18 E2 (maintenant, dans N minutes, à une date et une heure du site) ; verdict maquette M4
// (la validation ne regarde que le mode choisi ; bornes 1 à 1440) et M5 (date + heure : demain 06 h 30 possible).
import { describe, expect, it } from "vitest";
import { problemOf, requestOf, zonedToIso, type DialogValues } from "@/app/studio/publish";

const zone = "Europe/Zurich";
const now = Date.parse("2026-12-02T17:34:00Z"); // 18 h 34 à Zurich
const base: DialogValues = { mode: "suggested", minutes: "0", date: "", time: "" };

describe("dialogue Publier : règles (V2-18)", () => {
  it("convertit une date et une heure du site, et refuse l'heure qui n'existe pas (heure d'été)", () => {
    expect(zonedToIso("2026-12-03", "06:30", zone)).toBe("2026-12-03T05:30:00.000Z");
    expect(zonedToIso("2027-07-01", "06:30", zone)).toBe("2027-07-01T04:30:00.000Z");
    expect(zonedToIso("2027-03-28", "02:30", zone)).toBeNull();
    expect(zonedToIso("2026-12-03", "6:30", zone)).toBeNull();
  });

  it("ne bloque jamais un mode par le champ d'un autre (M4)", () => {
    expect(problemOf({ ...base, mode: "now", minutes: "2000" }, now, zone)).toBeNull();
    expect(problemOf({ ...base, mode: "suggested", minutes: "0" }, now, zone)).toBeNull();
    expect(problemOf({ ...base, mode: "in", minutes: "0" }, now, zone)).toBe("minutes");
    expect(problemOf({ ...base, mode: "in", minutes: "2000" }, now, zone)).toBe("minutes");
    expect(problemOf({ ...base, mode: "in", minutes: "45" }, now, zone)).toBeNull();
  });

  it("accepte demain 06 h 30, refuse aujourd'hui 06 h 30 (passé à l'heure du serveur) (M5)", () => {
    expect(problemOf({ ...base, mode: "at", date: "2026-12-03", time: "06:30" }, now, zone)).toBeNull();
    expect(problemOf({ ...base, mode: "at", date: "2026-12-02", time: "06:30" }, now, zone)).toBe("time");
    expect(problemOf({ ...base, mode: "at", date: "", time: "" }, now, zone)).toBe("time");
  });

  it("traduit chaque mode en une seule demande au serveur", () => {
    expect(requestOf({ ...base, mode: "in10" }, "", zone)).toEqual({ when: "in", minutes: 10 });
    expect(requestOf({ ...base, mode: "suggested" }, "2026-12-02T18:00:00Z", zone)).toEqual({
      when: "at",
      date: "2026-12-02",
      time: "19:00",
    });
  });
});
