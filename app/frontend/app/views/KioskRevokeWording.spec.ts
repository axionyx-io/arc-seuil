import { describe, expect, it } from "vitest";
import de from "@/locales/de.json";
import fr from "@/locales/fr.json";
import en from "@/locales/en.json";

// Exigences couvertes : ADM-11 (révocation d'une borne ; retouches d'Axionyx du 28/11 22h25). En allemand, UN SEUL verbe
// pour la révocation d'une borne : « widerrufen » (déjà majoritaire : bouton, statut, journal, retour d'action), jamais
// « sperren ». Le panneau de l'appareil courant dit que la session d'administration reste ouverte, jamais « déconnecté ».
const KEYS = [
  "revoke",
  "kiosk_revoked",
  "kiosk_revoke_confirm",
  "kiosk_revoke_current_title",
  "kiosk_revoke_current_warning",
  "kiosk_revoke_current_confirm",
] as const;

describe("révocation d'une borne : vocabulaire", () => {
  it("emploie « widerrufen » partout en allemand, jamais « sperren »", () => {
    const texts = [
      ...KEYS.map((k) => (de.app as Record<string, unknown>)[k] as string),
      de.app.feedback.kiosk_revoked,
      de.app.audit.labels.kiosk_revoked,
    ];
    for (const text of texts) expect(text.toLowerCase()).not.toMatch(/sperr/);
    for (const text of texts.slice(0, KEYS.length)) expect(text.toLowerCase()).toMatch(/widerruf/);
  });

  it("dit que la session d'administration reste ouverte, en FR, DE et EN", () => {
    expect(fr.app.kiosk_revoke_current_warning).toContain("votre session d'administration reste ouverte");
    expect(fr.app.kiosk_revoke_current_warning).not.toContain("déconnecté");
    expect(de.app.kiosk_revoke_current_warning).toContain("Ihre Administrationssitzung bleibt geöffnet");
    expect(en.app.kiosk_revoke_current_warning).toContain("your administration session stays open");
    expect(en.app.kiosk_revoke_current_warning).not.toContain("signed out");
  });
});
