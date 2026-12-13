// Import PDF (V2 point 16, plan §3.6 « Limites » et « Contrôles ») : refus clairs, jamais un texte vide ou faux en silence.
// - fichier : 10 Mo au plus, et un vrai PDF (en-tête « %PDF- ») et entier (« %%EOF » à la fin : un téléchargement
//   coupé est « endommagé », jamais lu à moitié en silence ; jusqu'à 64 Ko après « %%EOF » restent permis) ; protégé par mot de passe ou illisible par pdf.js : dit
//   tel quel (index.ts) ;
// - document : 40 pages au plus, lu en 20 s au plus (extract.ts) ;
// - contenu : sans couche texte → « image numérisée » s'il y a des images (pas d'OCR, P4), sinon « aucun texte » ;
//   police sans table Unicode sur la majorité du texte → refus ; sur une partie → zones « à vérifier ».
import { LIMITS, PdfImportError } from "./extract";
import type { ImportReport } from "./model";
import { MAX_IMAGE_PIXELS } from "./options";

export async function checkFile(file: Blob): Promise<void> {
  if (file.size > LIMITS.bytes) throw new PdfImportError("too_large");
  const head = new Uint8Array(await file.slice(0, 1024).arrayBuffer());
  const text = String.fromCharCode(...head);
  if (!text.includes("%PDF-")) throw new PdfImportError("unreadable_file");
  // « %%EOF » dans les 64 derniers Ko : des octets ajoutés après la fin (signature, outil d'envoi) restent acceptés
  // (pi2-m1) ; un fichier coupé ne l'a plus.
  const tail = new Uint8Array(await file.slice(Math.max(0, file.size - 65536)).arrayBuffer());
  let end = "";
  for (let i = 0; i < tail.length; i += 8192) end += String.fromCharCode(...tail.subarray(i, i + 8192));
  if (!end.includes("%%EOF")) throw new PdfImportError("damaged");
}

// Échec d'ouverture par pdf.js (pi-M2) : PasswordException = mot de passe d'ouverture ; tout autre (InvalidPDFException,
// MissingPDFException, structure illisible) = « endommagé ». Jamais un message générique pour un PDF protégé.
export function openFailure(e: unknown): PdfImportError {
  if (e instanceof PdfImportError) return e;
  return new PdfImportError(
    (e as { name?: string } | null)?.name === "PasswordException" ? "password" : "damaged",
  );
}

// Images de plus de MAX_IMAGE_PIXELS (pi-M1) : lues dans les dictionnaires d'images du fichier, en texte (un flux
// d'image n'est jamais dans un flux d'objets, son dictionnaire est donc toujours lisible) ; pdf.js ne les décode pas
// (options.ts), le rapport les compte.
export function oversizedImages(bytes: Uint8Array): number {
  let text = "";
  for (let i = 0; i < bytes.length; i += 65536)
    text += String.fromCharCode(...bytes.subarray(i, Math.min(bytes.length, i + 65536)));
  let count = 0;
  for (const m of text.matchAll(/\/Subtype\s*\/Image\b/g)) {
    const start = text.lastIndexOf("obj", m.index);
    const end = text.indexOf("stream", m.index);
    const dict = text.slice(Math.max(0, start), end < 0 ? m.index + 400 : end);
    const w = Number(/\/Width\s+(\d+)/.exec(dict)?.[1] ?? 0);
    const h = Number(/\/Height\s+(\d+)/.exec(dict)?.[1] ?? 0);
    if (w * h > MAX_IMAGE_PIXELS) count++;
  }
  return count;
}

export function checkContent(report: ImportReport, imageCount: number): void {
  if (report.sourceChars - report.unreadableChars < 10 && report.unreadableChars < 10)
    throw new PdfImportError(imageCount > 0 ? "scanned" : "no_text");
  if (report.unreadableChars > 0.5 * report.sourceChars) throw new PdfImportError("no_unicode");
}
