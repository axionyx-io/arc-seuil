// Règlement repris d'un fichier Markdown exporté d'une autre solution (guide de migration SaaS, Q-L3-17). Lecture
// dans le navigateur seulement : le texte remplit le formulaire, que le serveur valide et assainit à l'enregistrement
// comme une saisie (SafeMarkdown, 20 000 caractères ; titre 200). Un fichier qui commence par « # Titre » donne aussi
// le titre de la langue, et cette ligne est retirée du texte.
export const BODY_MAX = 20_000;
export const TITLE_MAX = 200;
export const FILE_MAX_BYTES = 256 * 1024;

export type MarkdownPolicy =
  { ok: true; title: string | null; body: string } | { ok: false; error: "empty" | "encoding" | "too_long" };

export function parseMarkdownPolicy(bytes: ArrayBuffer): MarkdownPolicy {
  if (bytes.byteLength > FILE_MAX_BYTES) return { ok: false, error: "too_long" };
  let text: string;
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    return { ok: false, error: "encoding" };
  }
  text = text.replace(/\r\n?/g, "\n").trim(); // TextDecoder retire déjà le BOM de tête (ignoreBOM: false)
  if (!text) return { ok: false, error: "empty" };
  let title: string | null = null;
  const heading = /^# +(.+)$/m.exec(text.split("\n", 1)[0] ?? "");
  if (heading) {
    title = heading[1].trim().slice(0, TITLE_MAX);
    text = text.slice(text.indexOf("\n") + 1 || text.length).trim();
  }
  if (!text) return { ok: false, error: "empty" };
  if (text.length > BODY_MAX) return { ok: false, error: "too_long" };
  return { ok: true, title, body: text };
}
