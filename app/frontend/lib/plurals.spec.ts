import { describe, expect, it } from "vitest";
import { createAppI18n, SUPPORTED_LOCALES } from "./i18n";

// Audit neutre du 26/11 (libellés) : « 1 fiches », « 1 visiteurs importés » — un nombre suivi d'un pluriel fixe.
// Les messages comptés par l'import du carnet et des visiteurs se lisent juste pour 1 comme pour plusieurs.
const COUNTED = [
  "app.visitors.import.preview",
  "app.visitors.import.apply",
  "app.visitors.import.done",
  "app.visits.import.done",
];
const ONE = { count: 1, created: 1, duplicates: 1, rejected: 1 };
const WRONG = /\b1 (fiches|visiteurs|lignes|Einträge|Besuchende|Zeilen|entries|visitors|rows)\b/;
// Type simplifié : l'inférence des clés de vue-i18n est trop profonde pour vue-tsc ici.
type Translate = (key: string, named: Record<string, number>) => string;

describe("messages comptés de l'import (VIS-07, VIS-10)", () => {
  it("n'écrivent jamais « 1 » suivi d'un pluriel, dans chaque langue", () => {
    for (const locale of SUPPORTED_LOCALES) {
      const i18n = createAppI18n(locale) as unknown as { global: { t: Translate } };
      for (const key of COUNTED) expect(i18n.global.t(key, ONE), `${locale} ${key}`).not.toMatch(WRONG);
    }
  });
});

// Contrôle du 28/11 (décision d'Axionyx 20h4x) : « 1 désactivés », « 1 créés » à l'écran Annuaire, et les
// autres « {nombre} + mot au pluriel ». Pluriels ICU de vue-i18n (« un | plusieurs »), le nombre passé à t().
type Plural = (key: string, named: Record<string, number>, plural: number) => string;
const ONE_AND_TWO: Record<string, Record<string, [string, string]>> = {
  fr: {
    "app.directory.counts.created": ["1 créé", "2 créés"],
    "app.directory.counts.reactivated": ["1 réactivé", "2 réactivés"],
    "app.directory.counts.deactivated": ["1 désactivé", "2 désactivés"],
    "app.visits.participants": ["1 participant", "2 participants"],
    "app.audit.chain_ok": ["1 événement vérifié", "2 événements vérifiés"],
    "app.stats.max": ["maximum 1 visite par jour", "maximum 2 visites par jour"],
    "app.stats.max_hour": ["maximum 1 arrivée par heure", "maximum 2 arrivées par heure"],
    "app.directory.aborted.guard": ["désactivé 1 compte sur", "désactivé 2 comptes sur"],
  },
  de: {
    "app.visits.participants": ["1 teilnehmende Person", "2 Teilnehmende"],
    "app.audit.chain_ok": ["1 Ereignis geprüft", "2 Ereignisse geprüft"],
    "app.stats.max": ["Maximum 1 Besuch pro Tag", "Maximum 2 Besuche pro Tag"],
    "app.stats.max_hour": ["höchstens 1 Ankunft pro Stunde", "höchstens 2 Ankünfte pro Stunde"],
  },
  en: {
    "app.visits.participants": ["1 participant", "2 participants"],
    "app.audit.chain_ok": ["1 event checked", "2 events checked"],
    "app.stats.max": ["maximum 1 visit per day", "maximum 2 visits per day"],
    "app.stats.max_hour": ["maximum 1 arrival per hour", "maximum 2 arrivals per hour"],
  },
};

describe("pluriels des nombres à l'écran", () => {
  it.each(Object.keys(ONE_AND_TWO))("%s : singulier pour 1, pluriel au-delà", (locale) => {
    const i18n = createAppI18n(locale) as unknown as { global: { t: Plural } };
    for (const [key, [one, two]] of Object.entries(ONE_AND_TWO[locale])) {
      expect(i18n.global.t(key, { count: 1, max: 1, active: 4, time: 0 }, 1), `${key} (1)`).toContain(one);
      expect(i18n.global.t(key, { count: 2, max: 2, active: 4, time: 0 }, 2), `${key} (2)`).toContain(two);
    }
  });
});
