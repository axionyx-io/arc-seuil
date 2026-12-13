// Geste final du 08/12 04h33 : le menu « Données » de l'éditeur riche montre l'entité et le site de la SESSION, jamais
// l'exemple fixe du schéma (« Acme SA ») ; personnes et date gardent l'exemple fictif.
import { afterEach, describe, expect, it } from "vitest";
import { richTextSchema, setSessionSamples, variableSample } from "@/lib/rich_text/schema";

describe("variableSample", () => {
  afterEach(() => setSessionSamples({ "tenant.name": null, "site.name": null }));

  it("rend l'entité et le site de la session à la place des exemples fixes", () => {
    setSessionSamples({ "tenant.name": "Initech SA", "site.name": "Siège — Combe-Aubert" });
    expect(variableSample("tenant.name")).toBe("Initech SA");
    expect(variableSample("site.name")).toBe("Siège — Combe-Aubert");
    expect(variableSample("tenant.name")).not.toBe(richTextSchema.variables["tenant.name"].sample);
  });

  it("garde l'exemple fictif du schéma pour une personne, et pour une valeur de session absente", () => {
    setSessionSamples({ "tenant.name": "Initech SA", "site.name": undefined });
    expect(variableSample("visitor.name")).toBe(richTextSchema.variables["visitor.name"].sample);
    expect(variableSample("site.name")).toBe(richTextSchema.variables["site.name"].sample);
  });

  it("rend la clé pour une donnée inconnue", () => {
    expect(variableSample("inconnue")).toBe("inconnue");
  });
});
