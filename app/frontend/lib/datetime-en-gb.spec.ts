import { describe, expect, it } from "vitest";
import { formatInZone, intlLocale } from "./datetime";

// Audit neutre du 26/11 (langues) : en anglais, les dates s'affichaient au format américain (« Nov 27, 2026 »,
// « 11/27/26 ») ; l'interface vise la Suisse et l'Europe : anglais britannique, jour avant mois.
describe("dates en anglais (en-GB)", () => {
  it("place le jour avant le mois, dans le fuseau du site", () => {
    const text = formatInZone("2026-11-27T09:30:00Z", "en", "Europe/Zurich");
    expect(text).toMatch(/^27 Nov 2026/);
    expect(
      new Intl.DateTimeFormat(intlLocale("en"), { dateStyle: "short" }).format(
        new Date("2026-11-27T12:00:00Z"),
      ),
    ).toBe("27/11/2026");
  });

  it("laisse le français et l'allemand inchangés", () => {
    expect(intlLocale("fr")).toBe("fr");
    expect(intlLocale("de")).toBe("de");
  });
});
