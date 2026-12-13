// Exigences couvertes : V2-14, V2-17 (Studio de 1024 à 1440 px) : libellés du dessin du parcours jamais rognés, coupés
// en morceaux lisibles (réel de la revue de code sur 191948c7, 12/12 : « …nschi-ld » sous WebKit).
import { describe, expect, it } from "vitest";
import { MIN_PIECE, wrapText } from "./wrap";

const COMPOUND = "Fahrzeugzulassungsbescheinigungsnummernschild";
// Largeur fixe par caractère (police à chasse fixe simulée) : résultat déterministe, sans navigateur.
const mono = (part: string) => part.length * 10;

describe("wrapText", () => {
  it("coupe aux espaces quand les mots tiennent", () => {
    expect(wrapText("Points de sécurité à confirmer", 120, mono)).toEqual([
      "Points de",
      "sécurité à",
      "confirmer",
    ]);
  });

  it("coupe un mot seul trop large au caractère, trait d'union en fin de morceau, chaque morceau dans la place", () => {
    for (let room = 60; room <= 300; room += 10) {
      const parts = wrapText(COMPOUND, room, mono);
      expect(parts.join("").replace(/-/g, "")).toBe(COMPOUND);
      for (const part of parts) expect(mono(part)).toBeLessThanOrEqual(room);
      for (const part of parts.slice(0, -1)) expect(part.endsWith("-")).toBe(true);
    }
  });

  it("aucun morceau de moins de 3 lettres, quelles que soient la place et la longueur du mot", () => {
    for (let extra = 0; extra <= 12; extra++) {
      const word = COMPOUND + "e".repeat(extra);
      for (let room = 60; room <= 300; room += 10) {
        const short = wrapText(word, room, mono)
          .map((part) => part.replace(/-$/, ""))
          .filter((piece) => piece.length < MIN_PIECE);
        expect(short, `mot de ${word.length} lettres, place ${room}`).toEqual([]);
      }
    }
  });
});
