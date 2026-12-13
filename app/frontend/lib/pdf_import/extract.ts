// Import PDF (V2 point 16, plan §3.6, étape 1) : lecture d'un document pdf.js déjà ouvert (dans son Worker) en modèle
// intermédiaire : morceaux de texte (position, taille, gras, italique, couleur), traits fins (bordures de tableau) et
// images. pdf.js est PASSÉ en argument (OPS) : le navigateur et le banc de fidélité (Node) lisent par le même code.
import type { PDFDocumentProxy, PDFPageProxy } from "pdfjs-dist";
import type { Dot, Fill, PdfImage, PdfModel, PdfPage, Rule, Run } from "./model";
import { symbolicText } from "./symbol_fonts";

export class PdfImportError extends Error {
  constructor(
    public code:
      | "too_large"
      | "too_many_pages"
      | "timeout"
      | "scanned"
      | "no_text"
      | "no_unicode"
      | "unreadable_file"
      | "password"
      | "damaged",
  ) {
    super(code);
  }
}

type Matrix = [number, number, number, number, number, number];
const IDENTITY: Matrix = [1, 0, 0, 1, 0, 0];

export function multiply(m1: Matrix, m2: Matrix): Matrix {
  return [
    m1[0] * m2[0] + m1[2] * m2[1],
    m1[1] * m2[0] + m1[3] * m2[1],
    m1[0] * m2[2] + m1[2] * m2[3],
    m1[1] * m2[2] + m1[3] * m2[3],
    m1[0] * m2[4] + m1[2] * m2[5] + m1[4],
    m1[1] * m2[4] + m1[3] * m2[5] + m1[5],
  ];
}

function apply(m: Matrix, x: number, y: number): [number, number] {
  return [m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5]];
}

// Cadre (haut-gauche, y vers le bas) d'un rectangle local [x0, y0, x1, y1] passé par la matrice courante.
function frame(m: Matrix, x0: number, y0: number, x1: number, y1: number, pageHeight: number) {
  const pts = [apply(m, x0, y0), apply(m, x1, y0), apply(m, x0, y1), apply(m, x1, y1)];
  const xs = pts.map((p) => p[0]);
  const ys = pts.map((p) => pageHeight - p[1]);
  const x = Math.min(...xs);
  const y = Math.min(...ys);
  return { x, y, w: Math.max(...xs) - x, h: Math.max(...ys) - y };
}

// Caractère qu'aucune table Unicode n'a pu traduire : zone privée, remplacement, contrôle.
// eslint-disable-next-line no-control-regex
const UNREADABLE = /[-�\u0000-\u0008\u000E-\u001F]/u;
export function isUnreadable(text: string): boolean {
  return UNREADABLE.test(text);
}

const BOLD_NAME = /bold|black|heavy|semibold|demibold|extrabold|ultrabold/i;
const ITALIC_NAME = /italic|oblique|kursiv/i;

function hexColor(args: unknown[]): string | null {
  const first = args[0];
  if (typeof first === "string" && /^#[0-9a-f]{6}$/i.test(first)) return first.toLowerCase();
  if (args.length >= 3 && args.slice(0, 3).every((v) => typeof v === "number")) {
    return `#${(args.slice(0, 3) as number[]).map((v) => Math.round(v).toString(16).padStart(2, "0")).join("")}`;
  }
  return null;
}

interface Glyph {
  ch: string;
  color: string | null;
  synthBold: boolean;
  hidden: boolean; // mode de rendu invisible (3) ou découpe seule (7) : jamais vu à l'écran
  spaceBefore: boolean; // une espace (glyphe, ou décalage TJ d'au moins 0,15 em) le précède dans le PDF
  advance: number; // largeur du glyphe, unités de la police
}

// Parcours de la liste d'opérations d'une page : matrice courante (pile save/restore), couleur de remplissage, mode de
// rendu du texte (remplir + contour = gras simulé), traits fins, images, et la suite des caractères dessinés (pour
// rapprocher la couleur de chaque morceau de la couche texte, dans le même ordre).
async function walkOperators(page: PDFPageProxy, OPS: Record<string, number>, height: number) {
  const list = await page.getOperatorList();
  const paints = new Set(
    [
      "fill",
      "eoFill",
      "fillStroke",
      "eoFillStroke",
      "stroke",
      "closeStroke",
      "closeFillStroke",
      "closeEOFillStroke",
    ]
      .map((n) => OPS[n])
      .filter((v): v is number => v !== undefined),
  );
  const strokes = new Set(["stroke", "closeStroke"].map((n) => OPS[n]));
  let ctm: Matrix = IDENTITY;
  let fill: string | null = "#000000";
  let renderMode = 0;
  const stack: { ctm: Matrix; fill: string | null; renderMode: number }[] = [];
  const rules: Rule[] = [];
  const images: PdfImage[] = [];
  const dots: Dot[] = [];
  const glyphs: Glyph[] = [];
  // Largeur réelle de l'espace de chaque police (glyphe « espace » dessiné), en fraction du corps : décide d'insérer un
  // blanc entre deux mots qu'un logiciel (Word) place sans caractère espace.
  const spaceEm = new Map<string, number>();
  let font = "";
  let pendingSpace = false;
  const fills: Fill[] = [];
  for (let i = 0; i < list.fnArray.length; i++) {
    const fn = list.fnArray[i];
    const args = (list.argsArray[i] ?? []) as unknown[];
    if (fn === OPS.save) stack.push({ ctm, fill, renderMode });
    else if (fn === OPS.restore) ({ ctm, fill, renderMode } = stack.pop() ?? { ctm, fill, renderMode });
    else if (fn === OPS.transform) ctm = multiply(ctm, args as Matrix);
    else if (fn === OPS.setFillRGBColor) fill = hexColor(args) ?? fill;
    else if (fn === OPS.setTextRenderingMode) renderMode = Number(args[0]) || 0;
    else if (fn === OPS.setFont) font = String(args[0] ?? "");
    else if (fn === OPS.showText || fn === OPS.showSpacedText) {
      for (const g of (args[0] as unknown[]) ?? []) {
        // Décalage TJ : en millièmes d'em, négatif = vers la droite ; ≥ 0,15 em = blanc voulu par le logiciel.
        if (typeof g === "number") {
          if (g <= -150) pendingSpace = true;
          continue;
        }
        const glyph = (typeof g === "object" && g ? g : {}) as {
          unicode?: string;
          isSpace?: boolean;
          width?: number;
        };
        const ch = glyph.unicode ?? "";
        // Code 32 ET caractère espace : une police réduite (LibreOffice) met un autre glyphe sous le code 32.
        if (
          glyph.isSpace &&
          glyph.unicode === " " &&
          typeof glyph.width === "number" &&
          glyph.width > 0 &&
          !spaceEm.has(font)
        )
          spaceEm.set(font, glyph.width); // unités de la police : ramenées au corps par sa fontMatrix (extractPage)
        // Ligatures (« ﬁ ») ramenées à leurs lettres (NFKC), comme la couche texte.
        for (const c of ch.normalize("NFKC")) {
          if (!c.trim()) {
            pendingSpace = true;
            continue;
          }
          glyphs.push({
            ch: c,
            color: fill,
            synthBold: renderMode === 2,
            hidden: renderMode === 3 || renderMode === 7,
            spaceBefore: pendingSpace,
            advance: typeof glyph.width === "number" ? glyph.width : 0,
          });
          pendingSpace = false;
        }
      }
    } else if (fn === OPS.constructPath) {
      // pdf.js ≥ 5 : [opération de dessin, [données du chemin], [minX, minY, maxX, maxY]] (repère local).
      const paint = typeof args[0] === "number" ? (args[0] as number) : OPS.fill;
      const mm = args[2] as ArrayLike<number> | null | undefined;
      if (!paints.has(paint as number) || !mm || mm.length < 4) continue;
      const box = frame(ctm, mm[0]!, mm[1]!, mm[2]!, mm[3]!, height);
      const thin = (box.h <= 2.5 && box.w >= 6) || (box.w <= 2.5 && box.h >= 6);
      if (thin) rules.push(box);
      else if (box.w >= 1.5 && box.w <= 9 && box.h >= 1.5 && box.h <= 9 && Math.abs(box.w - box.h) <= 1.5)
        dots.push({ ...box, filled: !strokes.has(paint) });
      else if (!strokes.has(paint) && box.w >= 6 && box.h >= 6 && fill && fill !== "#ffffff")
        fills.push({ ...box, color: fill }); // aplat coloré (fond de cellule, bandeau)
      else if (strokes.has(paint) && box.w >= 6 && box.h >= 6) {
        // Cadre tracé (rectangle en contour) : ses quatre côtés.
        rules.push(
          { ...box, h: 0 },
          { ...box, y: box.y + box.h, h: 0 },
          { ...box, w: 0 },
          { ...box, x: box.x + box.w, w: 0 },
        );
      }
    } else if (fn === OPS.paintImageXObject || fn === OPS.paintInlineImageXObject) {
      const box = frame(ctm, 0, 0, 1, 1, height);
      const key = typeof args[0] === "string" ? args[0] : `inline-${i}`;
      if (box.w >= 16 && box.h >= 16) images.push({ ...box, key });
    }
  }
  return { rules, images, dots, glyphs, spaceEm, fills };
}

interface TextItemLike {
  str: string;
  transform: number[];
  width: number;
  height: number;
  fontName: string;
}

export async function extractPage(page: PDFPageProxy, OPS: Record<string, number>): Promise<PdfPage> {
  const [x0, y0, x1, y1] = page.view as [number, number, number, number];
  const width = x1 - x0;
  const height = y1 - y0;
  const content = await page.getTextContent();
  const { rules, images, dots, glyphs, spaceEm, fills } = await walkOperators(page, OPS, y1);
  const fontName = (id: string): string => {
    try {
      return (page.commonObjs.get(id) as { name?: string } | undefined)?.name ?? "";
    } catch {
      return "";
    }
  };
  // Largeur de l'espace en fraction du corps : unités du glyphe × fontMatrix (0,001 pour TrueType et Type 1 ; autre pour
  // Type 3 et certaines polices incorporées : 0,591 lu sans elle sur le PDF LibreOffice, 0,25 avec).
  const emOf = (id: string, raw: number | undefined): number | undefined => {
    if (raw === undefined) return undefined;
    let scale = 0.001;
    try {
      const m = (page.commonObjs.get(id) as { fontMatrix?: number[] } | undefined)?.fontMatrix;
      if (m && typeof m[0] === "number" && m[0] > 0) scale = m[0];
    } catch {
      /* police non chargée : échelle par défaut */
    }
    return raw * scale;
  };
  const runs: Run[] = [];
  let cursor = 0;
  for (const raw of content.items as unknown[]) {
    const item = raw as TextItemLike;
    if (typeof item.str !== "string" || !item.str.trim()) continue;
    const [a, b, c, d, e, f] = item.transform as Matrix;
    const size = Math.hypot(c, d) || Math.hypot(a, b) || item.height;
    // Couleur et gras simulé : l'élément retrouvé dans la suite des caractères dessinés (mêmes premiers caractères,
    // dans l'ordre), à partir du dernier retrouvé ; introuvable → couleur inconnue, jamais celle d'un autre texte.
    const chars = [...item.str.normalize("NFKC")].filter((ch) => ch.trim());
    const probe = chars.slice(0, 4);
    let color: string | null = null;
    let synthBold = false;
    let hidden = false;
    let spaceBefore = true;
    let softHyphen = false;
    let letters = -1; // largeur des lettres du morceau (blancs exclus), en points ; -1 : inconnue
    for (let k = cursor; k < Math.min(glyphs.length, cursor + 400); k++) {
      if (probe.every((ch, n) => glyphs[k + n]?.ch === ch)) {
        color = glyphs[k]!.color;
        synthBold = glyphs[k]!.synthBold;
        hidden = glyphs[k]!.hidden;
        spaceBefore = glyphs[k]!.spaceBefore;
        const units = glyphs.slice(k, k + chars.length).reduce((n, g) => n + g.advance, 0);
        letters = emOf(item.fontName, units)! * size;
        cursor = k + chars.length;
        // Trait d'union conditionnel (U+00AD) dessiné en fin de ligne : pdf.js le retire de la couche texte ; on le
        // rend, car c'est la seule preuve d'une césure CERTAINE.
        if (glyphs[cursor]?.ch === "\u00AD" && !item.str.endsWith("\u00AD")) {
          softHyphen = true;
          cursor += 1;
        }
        break;
      }
    }
    // Blanc de largeur NULLE en tête d'un morceau collé au précédent (justifié de Chromium, trait d'union conditionnel
    // non coupé : « l'entre » + « ␠prise » au même point) : pas un blanc entre deux mots, retiré (relecture2 sauts.pdf).
    const before = runs[runs.length - 1];
    // zw-m1 : (largeur du morceau − celle de ses lettres) < 0,05 corps, collé ±2 % du corps, même ligne de base.
    if (
      before &&
      letters > 0 &&
      Math.abs(item.width) - letters < 0.05 * size && // blanc de largeur ≈ 0 : pas une vraie espace
      /^\s/.test(item.str) &&
      Math.abs(y1 - f - (before.y + before.size * 0.8 + y0)) < 0.2 * size &&
      Math.abs(e - x0 - (before.x + before.w)) < 0.02 * size
    )
      item.str = item.str.replace(/^\s+/, "");
    const name = fontName(item.fontName);
    const baseline = y1 - f;
    // Symbol et ZapfDingbats sans table Unicode : le symbole dessiné, jamais le code (« ✔ », pas « 4 »).
    const str = symbolicText(name, item.str);
    runs.push({
      text: softHyphen ? `${str.replace(/\s+$/, "")}\u00AD` : str,
      x: e - x0,
      y: baseline - size * 0.8 - y0,
      w: Math.abs(item.width),
      h: size,
      size,
      bold: BOLD_NAME.test(name) || synthBold,
      // Italique : nom de la police, ou inclinaison de la matrice (italique simulé par le logiciel qui a fait le PDF).
      italic: ITALIC_NAME.test(name) || (Math.abs(b) < 0.01 * size && Math.abs(c) > 0.08 * Math.abs(d)),
      color,
      unreadable: isUnreadable(str),
      // Hors de la page (rogné) : jamais rendu.
      hidden:
        hidden ||
        e - x0 > width ||
        e - x0 + Math.abs(item.width) < 0 ||
        baseline - y0 < 0 ||
        baseline - y0 > height + size,
      spaceEm: emOf(item.fontName, spaceEm.get(item.fontName)),
      spaceBefore,
      // Texte pivoté (filigrane en diagonale, texte vertical) : la matrice tourne le texte.
      rotated: Math.abs(b) > 0.05 * size,
    });
  }
  return {
    number: page.pageNumber,
    width,
    height,
    runs,
    rules: rules.map((r) => ({ ...r, x: r.x - x0, y: r.y - y0 })),
    images: images.map((r) => ({ ...r, x: r.x - x0, y: r.y - y0 })),
    dots: dots.map((r) => ({ ...r, x: r.x - x0, y: r.y - y0 })),
    fills: fills.map((r) => ({ ...r, x: r.x - x0, y: r.y - y0 })),
  };
}

export const LIMITS = { bytes: 10 * 1024 * 1024, pages: 40, seconds: 20 };

export async function extractPdf(
  doc: PDFDocumentProxy,
  OPS: Record<string, number>,
  deadline = Number.POSITIVE_INFINITY,
): Promise<PdfModel> {
  if (doc.numPages > LIMITS.pages) throw new PdfImportError("too_many_pages");
  const pages: PdfPage[] = [];
  for (let n = 1; n <= doc.numPages; n++) {
    if (Date.now() > deadline) throw new PdfImportError("timeout");
    pages.push(await extractPage(await doc.getPage(n), OPS));
  }
  return { pages };
}
