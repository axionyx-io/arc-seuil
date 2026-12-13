// Exigences couvertes : VIS-06 (visites récurrentes). Refonte visuelle du 27/11, point 16 : une série « Chaque jour »
// sautait le samedi et le dimanche sans le dire (case « Jours ouvrés seulement » cochée par défaut). Les dates de la
// série sont calculées comme VisitRecurrence.schedule (Ruby) et la phrase de récapitulatif dit les jours concernés.
import { describe, expect, it } from "vitest";
import { recurrenceSummary, seriesDates } from "./recurrence";
import { createAppI18n, SUPPORTED_LOCALES } from "./i18n";

type Translate = (key: string, named?: Record<string, unknown>) => string;
function translator(locale: string): Translate {
  return (createAppI18n(locale) as unknown as { global: { t: Translate } }).global.t;
}

describe("dates d'une série (même règle que VisitRecurrence.schedule)", () => {
  it("chaque jour ouvré : saute samedi et dimanche, du lundi 30/11 au vendredi 18/12/2026 = 15 visites", () => {
    const dates = seriesDates("2026-11-30", {
      freq: "daily",
      interval: 1,
      until: "2026-12-18",
      weekdays_only: true,
    });
    expect(dates).toHaveLength(15);
    expect(dates.some((d) => [0, 6].includes(new Date(`${d}T00:00:00Z`).getUTCDay()))).toBe(false);
  });
  it("chaque jour, case décochée : samedi et dimanche compris = 19 visites", () => {
    expect(
      seriesDates("2026-11-30", { freq: "daily", interval: 1, until: "2026-12-18", weekdays_only: false }),
    ).toHaveLength(19);
  });
  it("tous les 2 jours ouvrés seulement : les jours tombant un week-end sont sautés, jamais décalés", () => {
    expect(
      seriesDates("2026-11-30", { freq: "daily", interval: 2, until: "2026-12-07", weekdays_only: true }),
    ).toEqual(["2026-11-30", "2026-12-02", "2026-12-04"]); // 06/12 (dimanche) sauté, 08/12 après la fin
  });
  it("hebdomadaire et mensuelle : la case ne joue pas ; un 31 donne le dernier jour des mois courts", () => {
    expect(
      seriesDates("2026-11-28", { freq: "weekly", interval: 1, until: "2026-12-19", weekdays_only: true }),
    ).toEqual(["2026-11-28", "2026-12-05", "2026-12-12", "2026-12-19"]);
    expect(
      seriesDates("2027-01-31", { freq: "monthly", interval: 1, until: "2027-04-30", weekdays_only: false }),
    ).toEqual(["2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30"]);
  });
  it("au plus 400 occurrences, et rien sans date de fin valable", () => {
    expect(
      seriesDates("2026-11-30", { freq: "daily", interval: 1, until: "2027-11-30", weekdays_only: false }),
    ).toHaveLength(366);
    expect(seriesDates("2026-11-30", { freq: "daily", interval: 1, until: "", weekdays_only: true })).toEqual(
      [],
    );
    expect(
      seriesDates("2026-11-30", { freq: "daily", interval: 1, until: "2026-11-01", weekdays_only: true }),
    ).toEqual([]);
  });
});

describe("phrase de récapitulatif de la série (FR, DE, EN)", () => {
  const daily = { freq: "daily", interval: 1, until: "2026-12-18", weekdays_only: true };
  it("dit « jour ouvré, du lundi au vendredi » et le nombre de visites quand la case est cochée", () => {
    const t = translator("fr");
    const text = recurrenceSummary("2026-11-30", daily, t, "fr");
    expect(text).toContain("Chaque jour ouvré (du lundi au vendredi, sans le samedi ni le dimanche)");
    expect(text).toContain("30 novembre 2026");
    expect(text).toContain("18 décembre 2026");
    expect(text).toContain("15");
  });
  it("dit « samedi et dimanche compris » quand la case est décochée", () => {
    const text = recurrenceSummary("2026-11-30", { ...daily, weekdays_only: false }, translator("fr"), "fr");
    expect(text).toContain("samedi et dimanche compris");
    expect(text).toContain("19");
  });
  it("prévient quand la première visite tombe un week-end avec « jours ouvrés seulement »", () => {
    const text = recurrenceSummary("2026-11-28", daily, translator("fr"), "fr");
    expect(text).toContain("week-end");
  });
  it("chaque langue a sa phrase, sans clé brute ni phrase vide", () => {
    for (const locale of SUPPORTED_LOCALES) {
      const t = translator(locale);
      for (const rule of [
        daily,
        { ...daily, weekdays_only: false },
        { ...daily, interval: 3 },
        { ...daily, interval: 3, weekdays_only: false },
        { ...daily, freq: "weekly" },
        { ...daily, freq: "weekly", interval: 2 },
        { ...daily, freq: "monthly", until: "2027-03-30" },
        { ...daily, freq: "monthly", interval: 2, until: "2027-03-30" },
      ]) {
        const text = recurrenceSummary("2026-11-30", rule, t, locale);
        expect(text, `${locale} ${JSON.stringify(rule)}`).toMatch(/\d/);
        expect(text).not.toMatch(/app\.visits|\{|\}/);
      }
      expect(recurrenceSummary("2026-11-28", daily, t, locale)).not.toMatch(/app\.visits/);
    }
    expect(recurrenceSummary("2026-11-30", daily, translator("de"), "de")).toContain("Montag bis Freitag");
    expect(recurrenceSummary("2026-11-30", daily, translator("en"), "en")).toContain("Monday to Friday");
  });
  it("rien tant que la fréquence ou la date de fin manque", () => {
    expect(recurrenceSummary("2026-11-30", { ...daily, until: "" }, translator("fr"), "fr")).toBeNull();
    expect(recurrenceSummary("2026-11-30", { ...daily, freq: "" }, translator("fr"), "fr")).toBeNull();
  });
});
