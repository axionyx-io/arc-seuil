// Import PDF (V2 point 16, plan §3.6) — point d'entrée du navigateur. pdf.js est chargé À LA DEMANDE (jamais dans le
// paquet du kiosque ni au premier affichage du back-office) et lit le PDF dans SON Worker (pdf.worker, même origine,
// « worker-src 'self' » de la CSP) : un PDF hostile n'atteint que ce Worker de l'onglet de l'administrateur. Le serveur
// ne voit JAMAIS le PDF : il ne reçoit que le contenu reconstruit (SeuilDoc, validé par son schéma) et les images
// (contrôlées et réencodées par RichTextAsset).
import type { PDFDocumentProxy } from "pdfjs-dist";
import { checkContent, checkFile, openFailure, oversizedImages } from "./checks";
import { LIMITS, PdfImportError, extractPdf } from "./extract";
import { reconstruct } from "./layout";
import type { PdfImage, Reconstruction } from "./model";
import { MAX_IMAGE_PIXELS, PDF_OPTIONS } from "./options";
import { StandardFontDataFactory } from "./standard_fonts";

export { PdfImportError, LIMITS };
export type { Reconstruction };

export interface OpenedPdf {
  doc: PDFDocumentProxy;
  result: Reconstruction;
}

async function pdfjs() {
  const [lib, worker] = await Promise.all([
    import("pdfjs-dist"),
    import("pdfjs-dist/build/pdf.worker.min.mjs?url"),
  ]);
  if (!lib.GlobalWorkerOptions.workerSrc) lib.GlobalWorkerOptions.workerSrc = worker.default;
  return lib;
}

// Lit et reconstruit un PDF ; refus (PdfImportError) : trop lourd, pas un PDF, trop de pages, trop long, scanné, sans
// texte, police sans Unicode. Au-delà de 20 s, la lecture est ARRÊTÉE (Worker détruit), pas seulement ignorée.
export async function importPdf(file: File, seconds = LIMITS.seconds): Promise<OpenedPdf> {
  await checkFile(file);
  const lib = await pdfjs();
  const deadline = Date.now() + seconds * 1000;
  const bytes = new Uint8Array(await file.arrayBuffer());
  const oversized = oversizedImages(bytes);
  // Polices standard non incorporées : celles de pdf.js, servies par nos fichiers (standard_fonts.ts, item 6 du 11/12).
  const task = lib.getDocument({ data: bytes, ...PDF_OPTIONS, BinaryDataFactory: StandardFontDataFactory });
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new PdfImportError("timeout")), seconds * 1000);
  });
  try {
    const doc = await Promise.race([task.promise, timeout]).catch((e: unknown) => {
      throw openFailure(e);
    });
    const model = await Promise.race([
      extractPdf(doc, lib.OPS as unknown as Record<string, number>, deadline),
      timeout,
    ]);
    const result = reconstruct(model);
    result.report.oversizedImages = oversized;
    checkContent(
      result.report,
      model.pages.reduce((n, p) => n + p.images.length, 0),
    );
    return { doc, result };
  } catch (e) {
    void task.destroy();
    throw e;
  } finally {
    clearTimeout(timer);
  }
}

interface PdfjsImage {
  width: number;
  height: number;
  kind?: number;
  data?: Uint8ClampedArray | Uint8Array;
  bitmap?: ImageBitmap;
}

// Image d'une page en PNG (Blob), telle que pdf.js l'a décodée ; null si elle ne l'est pas (format non pris en charge).
export async function imageBlob(
  doc: PDFDocumentProxy,
  image: PdfImage & { page?: number },
  pageNumber: number,
): Promise<Blob | null> {
  const page = await doc.getPage(pageNumber);
  const obj = await new Promise<PdfjsImage | null>((resolve) => {
    try {
      page.objs.get(image.key, (o: unknown) => resolve((o as PdfjsImage) ?? null));
    } catch {
      resolve(null);
    }
    setTimeout(() => resolve(null), 3000);
  });
  // Jamais d'allocation au-delà du plafond (pi-M1), même si pdf.js en livrait une : l'image est « non reprise ».
  if (!obj || !obj.width || !obj.height || obj.width * obj.height > MAX_IMAGE_PIXELS) return null;
  const canvas = document.createElement("canvas");
  canvas.width = obj.width;
  canvas.height = obj.height;
  const ctx = canvas.getContext("2d");
  if (!ctx) return null;
  if (obj.bitmap) ctx.drawImage(obj.bitmap, 0, 0);
  else if (obj.data) {
    const px = obj.width * obj.height;
    const rgba = new Uint8ClampedArray(px * 4);
    const src = obj.data;
    if (src.length === px * 4) rgba.set(src);
    else if (src.length === px * 3)
      for (let i = 0; i < px; i++) rgba.set([src[i * 3]!, src[i * 3 + 1]!, src[i * 3 + 2]!, 255], i * 4);
    else if (src.length === px)
      for (let i = 0; i < px; i++) rgba.set([src[i]!, src[i]!, src[i]!, 255], i * 4);
    else return null;
    ctx.putImageData(new ImageData(rgba, obj.width, obj.height), 0, 0);
  } else return null;
  return await new Promise<Blob | null>((resolve) => canvas.toBlob((b) => resolve(b), "image/png"));
}

// Page du PDF dessinée dans un canvas (volet de gauche de la réconciliation), à la largeur demandée en pixels d'écran ;
// rend la taille de la page en points (viewBox du cadre de zone).
export async function renderPage(
  doc: PDFDocumentProxy,
  pageNumber: number,
  canvas: HTMLCanvasElement,
  width: number,
) {
  const page = await doc.getPage(pageNumber);
  const base = page.getViewport({ scale: 1 });
  const scale = width / base.width;
  const viewport = page.getViewport({ scale: scale * (window.devicePixelRatio || 1) });
  canvas.width = Math.floor(viewport.width);
  canvas.height = Math.floor(viewport.height);
  // Taille affichée par la feuille (largeur de la page, hauteur proportionnelle) : aucun style écrit par le script.
  await page.render({ canvas, viewport }).promise;
  return { width: base.width, height: base.height };
}
