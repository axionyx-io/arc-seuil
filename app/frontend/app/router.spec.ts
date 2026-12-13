import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { routes } from "./router";

// Chaque entrée du menu du back-office (App.vue) mène à une route déclarée : la vue RGPD-04 « Demandes des
// personnes » a été livrée avec son entrée de menu mais sans route (page vide), trouvée sur les captures de l'étape 3.
describe("menu du back-office", () => {
  const source = readFileSync(resolve(__dirname, "App.vue"), "utf8");
  const targets = [...source.matchAll(/\bto: "([^"]+)"/g)].map((m) => m[1]);
  const paths = new Set(routes.map((route) => route.path));

  it("ne propose que des entrées qui ont une route", () => {
    expect(targets.length).toBeGreaterThan(20);
    expect(targets.filter((target) => !paths.has(target))).toEqual([]);
  });
});
