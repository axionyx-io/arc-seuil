// Import PDF (V2 point 16) : du HTML reconstruit au document de l'éditeur (SeuilDoc). Couleurs ramenées à la palette
// lisible par la règle du collage (paletteColor), alignements en classes, puis le schéma Tiptap du profil du champ (un
// champ « Court » ne garde que des paragraphes : titres, listes et tableaux y deviennent du texte). AUCUN attribut style
// n'est jamais lu par le navigateur (CSP style-src 'self' : relu sous la vraie CSP par spec/system/admin/pdf_import_spec.rb). Les images reprennent la
// place de leur marqueur une fois téléversées ; une image refusée laisse une zone « à vérifier », jamais un trou muet.
import { Editor } from "@tiptap/core";
import { paletteColor } from "@/lib/rich_text/paste";
import { seuilExtensions } from "@/lib/rich_text/extensions";
import { allows, plainText, type Profile, type RichDoc, type RichNode } from "@/lib/rich_text/schema";
import { IMAGE_MARK } from "./model";

export interface PlacedAsset {
  asset: string;
  sha256: string;
}

// Styles du HTML intermédiaire (layout.ts n'en écrit que deux formes) remplacés par les classes du schéma, en texte.
export function classify(html: string): string {
  return html
    .replace(/<span style="color:(#[0-9a-f]{6})">/gi, (_m, hex: string) => {
      const key = paletteColor(hex);
      return key ? `<span class="rt-c-${key}">` : "<span>";
    })
    .replace(/ style="text-align:(center|right|justify)"/g, ' class="rt-al-$1"')
    .replace(/\sstyle="[^"]*"/g, "");
}

export function toDoc(html: string, profile: Profile): RichDoc {
  const clean = classify(html);
  const editor = new Editor({
    injectCSS: false, // jamais de <style> injecté (CSP style-src 'self', comme RichTextEditor)
    extensions: seuilExtensions({ profile, variableLabel: (k) => k, smartBlockLabel: (k) => k }),
    content: clean,
  });
  const doc = editor.getJSON() as RichDoc;
  editor.destroy();
  return doc;
}

const MARK = new RegExp(`^${IMAGE_MARK}(\\d+)⁣?$`);

function markIndex(node: RichNode): number | null {
  if (node.type !== "paragraph" || node.content?.length !== 1) return null;
  const m = MARK.exec((node.content[0]?.text ?? "").trim());
  return m ? Number(m[1]) : null;
}

// Marqueurs remplacés par les images téléversées (null = image non reprise : marqueur retiré). Rend le document et le
// nombre d'images non reprises.
export function placeImages(
  doc: RichDoc,
  profile: Profile,
  assets: (PlacedAsset | null)[],
  layouts: { width: number; align: "left" | "center" | "right" }[] = [],
): { doc: RichDoc; missing: number } {
  let missing = 0;
  const content: RichNode[] = [];
  for (const node of doc.content) {
    const index = markIndex(node);
    if (index === null) {
      content.push(node);
      continue;
    }
    const asset = assets[index];
    if (asset && allows(profile, "image"))
      content.push({
        type: "image",
        attrs: { asset: asset.asset, sha256: asset.sha256, alt: "", ...(layouts[index] ?? {}) },
      });
    else missing += 1;
  }
  if (!content.length) content.push({ type: "paragraph" });
  return { doc: { ...doc, content }, missing };
}

export function imageMarks(doc: RichDoc): number[] {
  return doc.content.map(markIndex).filter((i): i is number => i !== null);
}

// Part du texte du PDF retrouvée dans le document (caractères visibles), pour le rapport de fidélité.
export function textShare(doc: RichDoc, sourceChars: number): number {
  if (sourceChars <= 0) return 1;
  // Marqueurs d'image (IMAGE_MARK + index) hors du compte : ce ne sont pas des caractères du PDF.
  const got = plainText(doc)
    .replace(new RegExp(`${IMAGE_MARK}\\d+\u2063?`, "g"), "")
    .replace(/\s/g, "").length;
  return Math.min(1, got / sourceChars);
}

// Caractères visibles comptés comme le serveur (RichText::Document : texte NFC + 1 par donnée insérée), marqueurs
// d'image exclus : la limite `text_chars` du profil, annoncée AVANT d'insérer (geste du parcours 08/12).
export function visibleChars(doc: RichDoc | RichNode | null | undefined): number {
  if (!doc) return 0;
  if (doc.type === "variable") return 1;
  if (doc.type === "text") {
    // EXACTEMENT document.rb:226-229 : NUL effacé, NFC, puis POINTS DE CODE (String#length de Ruby), jamais les
    // unités UTF-16 de .length (« 😀a𝐀 » : 3, pas 5 ; pc-M1).
    const text = (doc.text ?? "").replace(new RegExp(`${IMAGE_MARK}\\d+\u2063?`, "g"), "");
    return [...text.split("\u0000").join("").normalize("NFC")].length;
  }
  return (doc.content ?? []).reduce((n, child) => n + visibleChars(child), 0);
}

// Ce que le profil du champ ne garde pas (champ Court : titres, listes, tableaux, images).
export function flattened(profile: Profile): string[] {
  return ["heading", "bulletList", "table", "image"].filter((t) => !allows(profile, t));
}
