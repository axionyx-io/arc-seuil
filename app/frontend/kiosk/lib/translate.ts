import type { Translations } from "@/kiosk/types";
// Texte paramétré par l'entité dans la langue du visiteur, sinon en français, sinon le repli fourni.
export function tr(texts: Translations | undefined, locale: string, fallback = ""): string {
  return texts?.[locale] || texts?.fr || fallback;
}
