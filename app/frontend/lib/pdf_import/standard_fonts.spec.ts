// Exigences couvertes : V2 point 16 (import PDF, aperçu). Lot du 11/12, item 6 : les polices standard
// de pdf.js sont servies par nos fichiers ; la fabrique couvre EXACTEMENT les fichiers du paquet épinglé, ne sert rien
// d'autre (ni cMap ni WebAssembly) et ne va chercher qu'une adresse de nos assets.
import { readdirSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import { STANDARD_FONT_FILES, StandardFontDataFactory } from "./standard_fonts";

const require = createRequire(import.meta.url);
const shipped = readdirSync(join(dirname(require.resolve("pdfjs-dist/package.json")), "standard_fonts"))
  .filter((name) => /\.(pfb|ttf)$/.test(name))
  .sort();

describe("polices standard de pdf.js (item 6 du 11/12)", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("couvre exactement les polices du paquet pdfjs-dist épinglé (14 fichiers, Foxit et Liberation)", () => {
    expect([...STANDARD_FONT_FILES].sort()).toEqual(shipped);
    expect(shipped).toHaveLength(14);
  });

  it("rend les octets d'un fichier de NOS assets ; jamais une autre origine", async () => {
    const fetched: string[] = [];
    vi.stubGlobal("fetch", async (url: string) => {
      fetched.push(url);
      return new Response(new Uint8Array([1, 2, 3]));
    });
    const data = await new StandardFontDataFactory({}).fetch({
      kind: "standardFontDataUrl",
      filename: "FoxitSerif.pfb",
    });
    expect(Array.from(data)).toEqual([1, 2, 3]);
    expect(fetched).toHaveLength(1);
    expect(fetched[0]).toMatch(/FoxitSerif.*\.pfb/);
    expect(fetched[0]).not.toMatch(/^[a-z]+:\/\//);
  });

  it("refuse cMap, WebAssembly, un fichier inconnu et une réponse en erreur", async () => {
    vi.stubGlobal("fetch", async () => new Response("", { status: 404 }));
    const factory = new StandardFontDataFactory();
    await expect(factory.fetch({ kind: "cMapUrl", filename: "Adobe-Japan1-UCS2.bcmap" })).rejects.toThrow(
      /aucune donnée/,
    );
    await expect(factory.fetch({ kind: "wasmUrl", filename: "openjpeg.wasm" })).rejects.toThrow(
      /aucune donnée/,
    );
    await expect(factory.fetch({ kind: "standardFontDataUrl", filename: "../secret.ttf" })).rejects.toThrow(
      /aucune donnée/,
    );
    await expect(factory.fetch({ kind: "standardFontDataUrl", filename: "FoxitSerif.pfb" })).rejects.toThrow(
      /HTTP 404/,
    );
  });
});
