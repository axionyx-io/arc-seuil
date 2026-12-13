// Exigences couvertes : REC-04 (poste d'accueil : arrivée et départ). Relecture du PDF du 28/11 (3.11, lot C, mineur b) :
// au registre, le bouton « Arrivé » (participe masculin) côtoyait le statut « Arrivée » de la même ligne. Les boutons de
// l'accueil disent l'action (« Enregistrer l'arrivée », « Enregistrer le départ »), jamais un participe accordé ni le
// libellé d'un statut, dans les trois langues.
import { describe, expect, it } from "vitest";
import fr from "@/locales/fr.json";
import de from "@/locales/de.json";
import en from "@/locales/en.json";

const expected = {
  fr: ["Enregistrer l'arrivée", "Enregistrer le départ"],
  de: ["Ankunft erfassen", "Weggang erfassen"],
  en: ["Record arrival", "Record departure"],
};

describe("boutons d'arrivée et de départ de l'accueil (REC-04)", () => {
  for (const [code, messages] of Object.entries({ fr, de, en })) {
    it(`${code} : une action, distincte des statuts`, () => {
      const { arrive, depart } = messages.app.desk;
      expect([arrive, depart]).toEqual(expected[code as keyof typeof expected]);
      const statuses = Object.values(messages.app.visits.statuses);
      expect(statuses).not.toContain(arrive);
      expect(statuses).not.toContain(depart);
    });
  }
});
