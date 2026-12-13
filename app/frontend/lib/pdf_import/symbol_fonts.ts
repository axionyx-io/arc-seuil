// Police standard ZapfDingbats SANS table Unicode (lot du 11/12, revue de code 14h49, Axionyx 14h51) : pdf.js rend alors dans la
// couche texte le CODE du caractère (« 4 3 l n ») au lieu du symbole dessiné (« ✔ ✓ ● ■ ») : un contenu inventé dans un
// règlement. Les codes 0x21-0x7E sont ramenés à Unicode par l'encodage intégré d'Adobe (glyphes a1…a191) ; tout autre
// code laisse le morceau ILLISIBLE (U+FFFD), donc « à vérifier », jamais une lettre à sa place. Un texte déjà en Unicode
// (table ToUnicode) n'est pas touché. Symbol n'est PAS traité : pdf.js le traduit déjà juste (« α », « ± », « × » ;
// mesuré par revue de code 15h48 avec pdfjs-dist 6.5.438) ; le reprendre abîmerait un texte correct.

// ZapfDingbats 0x21-0x7E : U+2701 + rang, sauf les places vides du bloc Dingbats de l'époque, prises ailleurs.
const DINGBATS_EXCEPTIONS: Record<number, number> = {
  0x25: 0x260e,
  0x2a: 0x261b,
  0x2b: 0x261e,
  0x48: 0x2605,
  0x6c: 0x25cf,
  0x6e: 0x25a0,
  0x73: 0x25b2,
  0x74: 0x25bc,
  0x75: 0x25c6,
  0x77: 0x25d7,
};

function dingbat(code: number): string {
  if (code < 0x21 || code > 0x7e) return "\uFFFD";
  return String.fromCodePoint(DINGBATS_EXCEPTIONS[code] ?? 0x2701 + code - 0x21);
}

export function isDingbatsFont(fontName: string): boolean {
  // Nom de base, sans le préfixe de sous-ensemble (« ABCDEF+ »).
  return /^(ZapfDingbats|ITCZapfDingbats|Dingbats)\b/i.test(fontName.replace(/^[A-Z]{6}\+/, ""));
}

// Texte du morceau ramené à Unicode pour ZapfDingbats ; tout autre texte rendu tel quel.
export function symbolicText(fontName: string, text: string): string {
  if (!isDingbatsFont(fontName)) return text;
  const chars = [...text];
  // Déjà en Unicode (table ToUnicode) : un caractère hors du jeu d'un octet suffit à le dire.
  if (chars.some((ch) => ch.codePointAt(0)! > 0xff)) return text;
  return chars.map((ch) => (/\s/.test(ch) ? ch : dingbat(ch.codePointAt(0)!))).join("");
}
