// Exigences couvertes : KIO-04, V2-2, V2-4 ; geste 7 de la revue de code du 13/12 (mineur m1) : civilité corrigée sur la fiche montrée,
// la borne ne doit plus saluer avec celle de la fiche (« Bonjour Madame Exempla » après le choix de « Monsieur »).
import { beforeEach, describe, expect, it } from "vitest";
import { createPinia, setActivePinia } from "pinia";
import { useKioskStore } from "./kiosk";
import type { Greeting } from "@/kiosk/types";

const card = {
  fields: [
    { key: "salutation", label: "Civilité", value: "ms" },
    { key: "first_name", label: "Prénom", value: "Camille" },
    { key: "last_name", label: "Nom", value: "Exempla" },
  ],
};
const fromCard = { fr: { hello: "Bonjour Madame Exempla", goodbye: "Au revoir Madame Exempla" } } as Greeting;
const fromPassage = {
  fr: { hello: "Bonjour Monsieur Exempla", goodbye: "Au revoir Monsieur Exempla" },
} as Greeting;

describe("salutation du « déjà venu·e » et civilité corrigée (point 2, V2-4)", () => {
  beforeEach(() => setActivePinia(createPinia()));

  function start(values: Record<string, string>) {
    const store = useKioskStore();
    store.locale = "fr";
    store.startReturning("jeton", fromCard, null, null, card, {
      first_name: "Camille",
      last_name: "Exempla",
      ...values,
    });
    return store;
  }

  it("fiche inchangée : salue avec la fiche", () => {
    expect(start({ salutation: "ms" }).greetingHello).toBe("Bonjour Madame Exempla");
  });

  it("civilité effacée : la fiche garde la sienne, comme au serveur", () => {
    expect(start({ salutation: "" }).greetingHello).toBe("Bonjour Madame Exempla");
  });

  it("civilité changée : plus de salutation d'après la fiche, puis celle du passage rendue à l'arrivée", () => {
    const store = start({ salutation: "mr" });
    expect(store.greetingHello).toBeNull();
    store.result = { greeting: fromPassage } as typeof store.result;
    expect(store.greetingHello).toBe("Bonjour Monsieur Exempla");
  });
});
