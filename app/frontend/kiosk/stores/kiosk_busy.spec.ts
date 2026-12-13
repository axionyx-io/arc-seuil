// Exigences couvertes : V2-18 P6 (état « utilisée » de chaque tablette dans l'administration) ; base+1 « QR busy »
// (regeste G d5eb7b67, 07/12 12:19) : un panneau ouvert sur l'accueil (QR « Continuer sur mon téléphone »,
// confidentialité) est un usage de la tablette ; le battement le dit au serveur, comme le repos le compte déjà.
import { beforeEach, describe, expect, it } from "vitest";
import { createPinia, setActivePinia } from "pinia";
import { heartbeatPayload, useKioskStore } from "./kiosk";
import type { KioskContext } from "@/kiosk/types";

const context = {
  kiosk: { public_id: "k1", name: "Tablette hall" },
  site: { public_id: "s1", name: "Siège", time_zone: "Europe/Zurich" },
  tenants: [
    {
      public_id: "acme",
      name: "Acme SA",
      colors: null,
      locales: ["fr", "de"],
      default_locale: "fr",
      visitor_types: [],
      release: { id: "r-v1", sha: "v1".padEnd(16, "0") },
    },
  ],
  locale: "fr",
  config_version: "v1",
} as KioskContext;

describe("battement de la tablette : « utilisée »", () => {
  beforeEach(() => {
    setActivePinia(createPinia());
    const store = useKioskStore();
    store.context = context;
    store.tenantId = "acme";
    store.locale = "fr";
    store.screen = "welcome";
  });

  it("accueil, rien d'ouvert : pas utilisée", () => {
    expect(heartbeatPayload(useKioskStore()).busy).toBe(false);
  });

  it("QR « Continuer sur mon téléphone » ouvert sur l'accueil : utilisée", () => {
    const store = useKioskStore();
    store.panelOpened();
    expect(store.inJourney).toBe(false);
    expect(heartbeatPayload(store).busy).toBe(true);
    store.panelClosed();
    expect(heartbeatPayload(store).busy).toBe(false);
  });

  it("envoi en cours sur l'accueil : utilisée", () => {
    const store = useKioskStore();
    store.submitting = true;
    expect(heartbeatPayload(store).busy).toBe(true);
  });

  it("parcours en cours : utilisée, et rien du visiteur dans le battement", () => {
    const store = useKioskStore();
    store.screen = "identity";
    const payload = heartbeatPayload(store);
    expect(payload.busy).toBe(true);
    expect(Object.keys(payload).sort()).toEqual(["applied", "busy", "failed", "releases"]);
    expect(payload.applied).toBe("v1");
    expect(payload.releases).toEqual(["v1".padEnd(16, "0")]);
  });
});
