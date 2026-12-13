// Exigences couvertes : V2 point 15 (images de l'éditeur). Revue de 453ce20e (l10) et geste de c6843e1f (Axionyx
// 04h49, MAJEUR) : chaque refus d'image dit sa vraie raison, y compris le plafond des requêtes (413, Seuil::BodyLimit,
// 6 Mio) qui répond AVANT le contrôleur : une photo de téléphone de 7 Mo est « trop lourde », jamais « pas pu être ajoutée ».
import { describe, expect, it } from "vitest";
import { ApiError } from "@/lib/api";
import { imageRefusalKey } from "./assets";

const refused = (status: number, details?: string[]) =>
  new ApiError(status, details ? { error: "invalid", details } : { error: "payload_too_large" });

describe("imageRefusalKey : message d'un refus d'image", () => {
  it("dit « trop lourde » pour le refus du contrôleur ET pour le plafond des requêtes (413)", () => {
    expect(imageRefusalKey(refused(422, ["rich_text.image_too_large"]))).toBe(
      "app.rich_text.errors.image_too_large",
    );
    expect(imageRefusalKey(refused(413))).toBe("app.rich_text.errors.image_too_large");
  });

  it("dit « trop grande », « pas une image », « occupé », sinon « pas pu être ajoutée »", () => {
    expect(imageRefusalKey(refused(422, ["rich_text.image_dimensions"]))).toBe(
      "app.rich_text.errors.image_dimensions",
    );
    expect(imageRefusalKey(refused(422, ["rich_text.image_type"]))).toBe("app.rich_text.image_invalid");
    expect(imageRefusalKey(refused(503))).toBe("app.rich_text.errors.busy");
    expect(imageRefusalKey(new Error("réseau"))).toBe("app.rich_text.errors.image_upload");
  });
});
