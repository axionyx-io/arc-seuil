// Import PDF (V2 point 16, plan §3.6) : modèle intermédiaire, en points PDF, origine en HAUT à gauche de la page
// (y croît vers le bas), indépendant de pdf.js (les mêmes fonctions servent le navigateur et le banc de fidélité).

export interface Box {
  x: number;
  y: number;
  w: number;
  h: number;
}

// Morceau de texte d'une même police, taille et couleur, tel que pdf.js le lit dans la couche texte.
export interface Run extends Box {
  text: string;
  size: number;
  bold: boolean;
  italic: boolean;
  color: string | null; // « #rrggbb » de remplissage, null = inconnu
  unreadable: boolean; // police sans table Unicode (caractères privés, U+FFFD, contrôles)
  underline?: boolean; // trait fin sous la ligne de base (layout.ts)
  hidden?: boolean; // non rendu : mode invisible, hors page, ou recouvert par un autre texte (layout.ts)
  spaceBefore?: boolean; // le PDF a une espace avant ce morceau (glyphe ou décalage TJ) ; absent = inconnu
  rotated?: boolean; // texte pivoté (filigrane, vertical)
  spaceEm?: number; // largeur de l'espace de sa police, en fraction du corps (absente : la police n'en dessine pas)
}

// Trait ou rectangle plein fin (bordure de tableau tracée).
export type Rule = Box;

export interface PdfImage extends Box {
  key: string; // identifiant de l'image dans la page (pdf.js)
}

// Petite forme pleine ou en contour à gauche d'une ligne : puce dessinée (Chromium, LibreOffice dessinent les puces).
export interface Dot extends Box {
  filled: boolean;
}

export interface PdfPage {
  number: number; // 1…
  width: number;
  height: number;
  runs: Run[];
  rules: Rule[];
  images: PdfImage[];
  dots: Dot[];
  fills?: Fill[]; // aplats colorés (fonds de cellule, bandeaux)
}

export interface Fill extends Box {
  color: string;
}

export interface PdfModel {
  pages: PdfPage[];
}

// Zone « à vérifier », liée des deux côtés de l'écran de réconciliation (page et cadre dans le PDF, extrait dans le texte).
export interface Zone {
  kind:
    | "unruled_table"
    | "unreadable"
    | "dropped"
    | "image_failed"
    | "scanned_page"
    | "hidden_text"
    | "inferred_space"
    | "watermark"
    | "pale_text"
    | "probable_table"
    | "layout_guess"
    | "drop_cap"
    | "superscript"
    | "rejoined_word"
    | "layout_guess_group";
  page: number;
  box: Box;
  excerpt: string;
  count?: number; // layout_guess_group : nombre de lignes réunies
  lines?: string[]; // layout_guess_group : extrait de chaque ligne, listé au dépliage
}

export interface ImportReport {
  pages: number;
  sourceChars: number; // caractères visibles lus dans le PDF (en-têtes et pieds répétés retirés)
  headings: number;
  lists: number;
  tables: number;
  images: number;
  repeated: number; // lignes d'en-tête ou de pied répétées retirées
  joined: number; // mots coupés en fin de ligne recollés
  unreadableChars: number; // caractères d'une police sans table Unicode
  marks: number; // signes de mise en page retirés à dessein (marqueurs de liste, tirets de coupure) : hors part du texte
  oversizedImages: number; // images de plus de MAX_IMAGE_PIXELS, jamais décodées (pi-M1), dites dans le rapport
  zones: Zone[];
}

export interface Reconstruction {
  html: string; // HTML intermédiaire (styles en ligne), ramené au schéma fermé par cleanPaste
  images: PdfImage[]; // dans l'ordre des marqueurs IMAGE_MARK + index
  imagePages: number[]; // page de chaque image
  imageLayouts: { width: number; align: "left" | "center" | "right" }[]; // largeur (%) et place d'origine de chaque image
  report: ImportReport;
}

// Marqueur d'image dans le HTML intermédiaire (paragraphe seul, remplacé par le nœud image après téléversement).
export const IMAGE_MARK = "⁣PDFIMG:";

export function union(boxes: Box[]): Box {
  const x = Math.min(...boxes.map((b) => b.x));
  const y = Math.min(...boxes.map((b) => b.y));
  const r = Math.max(...boxes.map((b) => b.x + b.w));
  const bottom = Math.max(...boxes.map((b) => b.y + b.h));
  return { x, y, w: r - x, h: bottom - y };
}
