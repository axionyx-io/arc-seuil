// Polices standard de pdf.js (lot du 11/12, item 6, Axionyx 11h37) : un PDF qui nomme Helvetica, Times, Courier, Symbol
// ou ZapfDingbats SANS les incorporer était dessiné avec les polices du système du navigateur (Firefox : Times
// « serré », chasses de Times et glyphes d'une autre police). pdf.js reçoit désormais les polices libres qu'il prévoit
// pour ces noms (pdfjs-dist/standard_fonts : Foxit, BSD-3-Clause ; Liberation Sans, GPL-2.0 avec exception de police ;
// NOTICE.md), servies par NOS fichiers (assets Vite empreintés, même origine, CSP inchangée) : aucune ressource
// extérieure, et seulement les fichiers qu'un PDF demande, à la demande. Rien d'autre n'est servi par cette fabrique
// (ni cMap ni WebAssembly : refus, comme avant).
const FONTS: Record<string, () => Promise<{ default: string }>> = {
  "FoxitDingbats.pfb": () => import("pdfjs-dist/standard_fonts/FoxitDingbats.pfb?url"),
  "FoxitFixed.pfb": () => import("pdfjs-dist/standard_fonts/FoxitFixed.pfb?url"),
  "FoxitFixedBold.pfb": () => import("pdfjs-dist/standard_fonts/FoxitFixedBold.pfb?url"),
  "FoxitFixedBoldItalic.pfb": () => import("pdfjs-dist/standard_fonts/FoxitFixedBoldItalic.pfb?url"),
  "FoxitFixedItalic.pfb": () => import("pdfjs-dist/standard_fonts/FoxitFixedItalic.pfb?url"),
  "FoxitSerif.pfb": () => import("pdfjs-dist/standard_fonts/FoxitSerif.pfb?url"),
  "FoxitSerifBold.pfb": () => import("pdfjs-dist/standard_fonts/FoxitSerifBold.pfb?url"),
  "FoxitSerifBoldItalic.pfb": () => import("pdfjs-dist/standard_fonts/FoxitSerifBoldItalic.pfb?url"),
  "FoxitSerifItalic.pfb": () => import("pdfjs-dist/standard_fonts/FoxitSerifItalic.pfb?url"),
  "FoxitSymbol.pfb": () => import("pdfjs-dist/standard_fonts/FoxitSymbol.pfb?url"),
  "LiberationSans-Bold.ttf": () => import("pdfjs-dist/standard_fonts/LiberationSans-Bold.ttf?url"),
  "LiberationSans-BoldItalic.ttf": () =>
    import("pdfjs-dist/standard_fonts/LiberationSans-BoldItalic.ttf?url"),
  "LiberationSans-Italic.ttf": () => import("pdfjs-dist/standard_fonts/LiberationSans-Italic.ttf?url"),
  "LiberationSans-Regular.ttf": () => import("pdfjs-dist/standard_fonts/LiberationSans-Regular.ttf?url"),
};

export const STANDARD_FONT_FILES = Object.keys(FONTS);

export class StandardFontDataFactory {
  // Signature imposée par pdf.js (BinaryDataFactory) : options ignorées, aucune URL de base.
  constructor(_options?: unknown) {}

  async fetch({ kind, filename }: { kind: string; filename: string }): Promise<Uint8Array> {
    const load = kind === "standardFontDataUrl" ? FONTS[filename] : undefined;
    if (!load) throw new Error(`Seuil : aucune donnée ${kind} servie (${filename})`);
    const response = await fetch((await load()).default, { credentials: "same-origin" });
    if (!response.ok)
      throw new Error(`Seuil : police standard ${filename} illisible (HTTP ${response.status})`);
    return new Uint8Array(await response.arrayBuffer());
  }
}
