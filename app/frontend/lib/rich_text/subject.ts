// Objet d'e-mail (G10, contrôle du 02/12 18h15) : une ligne de texte avec les MÊMES pastilles de données que le corps.
// Stocké en chaîne « {{clé}} » (EmailTemplate::PLACEHOLDER, inchangé côté serveur) ; ici converti en document d'une ligne.
import type { JSONContent } from "@tiptap/core";

const PLACEHOLDER = /\{\{\s*([a-z_.]+)\s*\}\}/g;

// Chaîne → contenu d'un paragraphe : seules les données de l'e-mail deviennent des pastilles, le reste reste du texte.
export function subjectToDoc(subject: string, allowed: readonly string[]): JSONContent {
  const content: JSONContent[] = [];
  let position = 0;
  for (const match of subject.matchAll(PLACEHOLDER)) {
    const key = match[1] ?? "";
    if (!allowed.includes(key)) continue;
    if (match.index > position) content.push({ type: "text", text: subject.slice(position, match.index) });
    content.push({ type: "variable", attrs: { key } });
    position = match.index + match[0].length;
  }
  if (position < subject.length) content.push({ type: "text", text: subject.slice(position) });
  return { type: "doc", content: [{ type: "paragraph", content }] };
}

// Document d'une ligne → chaîne stockée.
export function docToSubject(doc: JSONContent): string {
  const nodes = doc.content?.[0]?.content ?? [];
  return nodes
    .map((node) => (node.type === "variable" ? `{{${String(node.attrs?.key)}}}` : (node.text ?? "")))
    .join("")
    .replace(/\s+/g, " ");
}
