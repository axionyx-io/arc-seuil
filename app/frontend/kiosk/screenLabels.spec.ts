// Exigences couvertes : KIO-06 (règlement signé), KIO-12 (consignes ou vidéo de sécurité), ADM-04 (parcours par type de
// visiteur). Relecture du PDF du 28/11 (P16, P21 ; décision d'Axionyx 09h52, lot C) : dans le parcours d'un type de
// visiteur, deux écrans portaient presque le même nom (« Consignes de sécurité » et « Consignes ou vidéo de sécurité ») et,
// sur la borne, deux écrans le même titre. Les deux écrans restent ; l'écran du règlement s'appelle « Règlement à signer »
// (admin du parcours et borne), et aucun écran du parcours n'en homonyme un autre, dans aucune langue.
import { describe, expect, it } from "vitest";
import fr from "@/locales/fr.json";
import de from "@/locales/de.json";
import en from "@/locales/en.json";

type Locale = typeof fr;
const locales: Record<string, Locale> = { fr, de, en };
const tasksName: Record<string, string> = {
  fr: "Points de sécurité à confirmer",
  de: "Sicherheitspunkte bestätigen",
  en: "Safety items to confirm",
};
const policyName: Record<string, string> = {
  fr: "Règlement à signer",
  de: "Hausordnung zum Unterschreiben",
  en: "Policy to sign",
};

describe("noms des écrans du parcours (P21)", () => {
  for (const [code, messages] of Object.entries(locales)) {
    it(`${code} : l'écran du règlement s'appelle « ${policyName[code]} » dans l'admin du parcours et sur la borne`, () => {
      expect(messages.app.admin.screens.policy).toBe(policyName[code]);
      expect(messages.kiosk.policy_title).toBe(policyName[code]);
    });

    it(`${code} : aucun écran du parcours ne porte le nom d'un autre (admin et titres de la borne)`, () => {
      const admin = Object.values(messages.app.admin.screens).map((s) => s.toLowerCase());
      expect(new Set(admin).size).toBe(admin.length);
      // Écran des points à confirmer (tâches) : nommé pour ce qu'il fait, plus « Consignes de sécurité » à côté de
      // « Consignes ou vidéo de sécurité ».
      expect(messages.app.admin.screens.tasks).toBe(tasksName[code]);
      expect(messages.kiosk.tasks_title).toBe(tasksName[code]);
      const titles = [messages.kiosk.policy_title, messages.kiosk.tasks_title, messages.kiosk.safety_title];
      expect(new Set(titles).size).toBe(3);
    });
  }
});
