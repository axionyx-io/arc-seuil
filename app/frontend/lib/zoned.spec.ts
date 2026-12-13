import { describe, expect, it } from "vitest";
import { wallClockInZone } from "./zoned";

// INT-11 : heure d'une invitation Outlook (UTC) lue dans le fuseau du site, changements d'heure compris.
describe("wallClockInZone", () => {
  it("rend la date et l'heure murales du fuseau", () => {
    expect(wallClockInZone("2026-11-20T09:00:00Z", "Europe/Zurich")).toEqual({
      date: "2026-11-20",
      time: "10:00",
    });
    expect(wallClockInZone("2026-07-20T09:00:00Z", "Europe/Zurich")).toEqual({
      date: "2026-07-20",
      time: "11:00",
    });
    expect(wallClockInZone("2026-11-20T23:30:00Z", "Europe/Zurich")).toEqual({
      date: "2026-11-21",
      time: "00:30",
    });
  });
});
