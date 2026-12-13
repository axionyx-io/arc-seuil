// @vitest-environment node
// Exigences couvertes : V2 point 16, CDC de la V2 §16 (P4 scanné refusé sans OCR, limites 10 Mo / 40 pages / 20 s, police sans
// Unicode jamais rendue vide ou fausse en silence, PDF piégé inerte) ; plan §3.6 « Limites », « Contrôles », « Sécurité ».
import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { getDocument, OPS } from "pdfjs-dist/legacy/build/pdf.mjs";
import type { PDFDocumentProxy } from "pdfjs-dist";
import { checkContent, checkFile, openFailure, oversizedImages } from "./checks";
import { LIMITS, PdfImportError, extractPdf } from "./extract";
import { reconstruct } from "./layout";
import type { PdfModel, Run } from "./model";
import { MAX_IMAGE_PIXELS, PDF_OPTIONS } from "./options";

const ops = OPS as unknown as Record<string, number>;
const open = async (name: string) =>
  (await getDocument({
    data: new Uint8Array(readFileSync(`spec/fixtures/pdf_import/${name}.pdf`)),
    ...PDF_OPTIONS,
  }).promise) as unknown as PDFDocumentProxy;
const code = async (p: Promise<unknown> | (() => unknown)) => {
  try {
    await (typeof p === "function" ? p() : p);
    return null;
  } catch (e) {
    return e instanceof PdfImportError ? e.code : `autre : ${String(e)}`;
  }
};

describe("refus de l'import PDF", () => {
  it("fichier de plus de 10 Mo : refusé AVANT toute lecture", async () => {
    const big = new Blob([new Uint8Array(LIMITS.bytes + 1)]);
    expect(LIMITS.bytes).toBe(10 * 1024 * 1024);
    expect(await code(checkFile(big))).toBe("too_large");
  });

  it("fichier qui n'est pas un PDF (en-tête %PDF- absent) : refusé", async () => {
    expect(await code(checkFile(new Blob(["<html>pas un pdf</html>"])))).toBe("unreadable_file");
    expect(
      await code(checkFile(new Blob([readFileSync("spec/fixtures/pdf_import/01_titres.pdf")]))),
    ).toBeNull();
  });

  it("plus de 40 pages : refusé sans lire les pages", async () => {
    const doc = {
      numPages: 41,
      getPage: () => Promise.reject(new Error("ne doit pas être lu")),
    } as unknown as PDFDocumentProxy;
    expect(await code(extractPdf(doc, ops))).toBe("too_many_pages");
  });

  it("au-delà de 20 s : la lecture s'arrête (« timeout »)", async () => {
    expect(LIMITS.seconds).toBe(20);
    expect(await code(extractPdf(await open("08_pages"), ops, Date.now() - 1))).toBe("timeout");
  });

  it("PDF scanné (une image, aucune couche texte) : « image numérisée », sans OCR", async () => {
    const model = await extractPdf(await open("90_scanne"), ops);
    const r = reconstruct(model);
    expect(await code(() => checkContent(r.report, model.pages[0]!.images.length))).toBe("scanned");
  });

  it("aucun texte ni image : « aucun texte »", () => {
    const r = reconstruct({
      pages: [{ number: 1, width: 595, height: 842, runs: [], rules: [], images: [], dots: [] }],
    });
    expect(() => checkContent(r.report, 0)).toThrow(expect.objectContaining({ code: "no_text" }));
  });

  const run = (text: string, y: number): Run => ({
    text,
    x: 72,
    y,
    w: 300,
    h: 12,
    size: 12,
    bold: false,
    italic: false,
    color: null,
    unreadable: /[-�]/u.test(text),
  });
  const page = (runs: Run[]): PdfModel => ({
    pages: [{ number: 1, width: 595, height: 842, runs, rules: [], images: [], dots: [] }],
  });

  it("police sans table Unicode sur la majorité du texte : refus, jamais un texte faux", () => {
    const r = reconstruct(page([run("", 100), run("Titre", 130)]));
    expect(() => checkContent(r.report, 0)).toThrow(expect.objectContaining({ code: "no_unicode" }));
  });

  it("police sans table Unicode sur une partie : repris, la zone est « à vérifier » avec sa page et son cadre", () => {
    const r = reconstruct(
      page([run("Texte lisible de la première ligne du document.", 100), run(" illisible", 130)]),
    );
    expect(() => checkContent(r.report, 0)).not.toThrow();
    expect(r.report.zones).toEqual([
      expect.objectContaining({ kind: "unreadable", page: 1, excerpt: expect.stringContaining("illisible") }),
    ]);
  });

  it("PDF piégé (JavaScript à l'ouverture) : le texte est repris, rien ne s'exécute", async () => {
    const calls: string[] = [];
    const g = globalThis as Record<string, unknown>;
    const saved = { alert: g.alert, fetch: g.fetch };
    g.alert = () => calls.push("alert");
    g.fetch = () => (calls.push("fetch"), Promise.reject(new Error("réseau interdit")));
    try {
      const r = reconstruct(await extractPdf(await open("91_piege_js"), ops));
      expect(r.html).toContain("Texte du piège JavaScript");
      expect(calls).toEqual([]);
    } finally {
      Object.assign(g, saved);
    }
  });
});

// Revue pi-M1, pi-M2, pi-M4 (Axionyx 08/12, Axionyx 03h40) ; PDF pièges : script/pdf_import/make_traps.py.
describe("PDF abîmés, protégés, mixtes et bombes d'image", () => {
  const bytes = (name: string) => new Uint8Array(readFileSync(`spec/fixtures/pdf_import/${name}.pdf`));
  const openRaw = (name: string) =>
    getDocument({ data: bytes(name), ...PDF_OPTIONS }).promise as unknown as Promise<PDFDocumentProxy>;

  it("protégé par mot de passe : « protégé par mot de passe », jamais un « illisible » générique", async () => {
    expect(await code(checkFile(new Blob([bytes("94_mot_de_passe")])))).toBeNull();
    expect(await code(openRaw("94_mot_de_passe").catch((e: unknown) => Promise.reject(openFailure(e))))).toBe(
      "password",
    );
  });

  it("tronqué (téléchargement coupé) : « endommagé » dès le fichier, et pdf.js le refuse aussi", async () => {
    expect(await code(checkFile(new Blob([bytes("95_tronque")])))).toBe("damaged");
    expect(await code(openRaw("95_tronque").catch((e: unknown) => Promise.reject(openFailure(e))))).toBe(
      "damaged",
    );
  });

  it("PDF valide suivi d'octets après %%EOF (8 Ko) : accepté, pas « endommagé » (pi2-m1)", async () => {
    const tail = new Uint8Array(8192).fill(0x20);
    expect(await code(checkFile(new Blob([bytes("01_titres"), tail])))).toBeNull();
  });

  it("corrompu au milieu : soit refusé, soit repris À L'IDENTIQUE de sa source ; jamais un texte partiel en silence", async () => {
    const outcome = await code(async () => {
      const r = reconstruct(await extractPdf(await openRaw("96_corrompu"), ops));
      const source = reconstruct(await extractPdf(await open("01_titres"), ops));
      expect(r.html).toBe(source.html);
    });
    expect([null, "damaged"]).toContain(outcome);
  });

  it("bombe d'image (20 000 × 20 000 en 50 Ko) : jamais décodée, comptée, texte repris, en moins de 2 s", async () => {
    expect(MAX_IMAGE_PIXELS).toBe(16_000_000);
    expect(PDF_OPTIONS.maxImageSize).toBe(MAX_IMAGE_PIXELS);
    expect(oversizedImages(bytes("93_bombe_image"))).toBe(1);
    const t0 = Date.now();
    const r = reconstruct(await extractPdf(await openRaw("93_bombe_image"), ops));
    expect(Date.now() - t0).toBeLessThan(2000);
    expect(r.html).toContain("Texte avec une image geante");
    expect(r.images).toHaveLength(0);
    for (const name of ["01_titres", "05_images", "10_reglement_interieur", "12_plaquette_accueil"])
      expect(oversizedImages(bytes(name)), name).toBe(0);
  });

  it("mixte (page 1 en texte, page 2 scannée) : page 1 reprise, page 2 signalée « image numérisée », non reprise", async () => {
    const model = await extractPdf(await openRaw("92_mixte"), ops);
    const r = reconstruct(model);
    expect(() => checkContent(r.report, 1)).not.toThrow();
    expect(r.html).toContain("Cette page est en texte");
    expect(r.images).toHaveLength(0);
    expect(r.report.zones).toEqual([expect.objectContaining({ kind: "scanned_page", page: 2, excerpt: "" })]);
  });
});
