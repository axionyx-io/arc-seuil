// Ouverture d'un PDF par pdf.js (V2 point 16, plan §3.6, sécurité) — mêmes options au navigateur et au banc :
// - pdf.js 6.5.438 (épinglé dans package.json) : aucun chemin d'évaluation de code ne subsiste (l'option isEvalSupported
//   a disparu avec lui ; CVE-2024-4367 corrigé depuis 4.2.67) ; ni scripts (aucun visionneur, aucun bac à sable chargé),
//   ni formulaires XFA ;
// - polices jamais installées dans la page (disableFontFace : glyphes dessinés en chemins, aucune règle @font-face, CSP
//   inchangée), mais leur nom lu (fontExtraProperties : gras d'après « …-Bold ») ;
// - aucune ressource extérieure : ni cMap ni WebAssembly téléchargés (une image JPEG 2000 ou JBIG2 non décodable est dite
//   « à vérifier », jamais cherchée ailleurs) ; au navigateur, les polices standard non incorporées (Helvetica, Times,
//   Courier, Symbol, ZapfDingbats) sont celles de pdf.js, servies par NOS fichiers (standard_fonts.ts, index.ts ; lot du
//   11/12, item 6) ; au banc (Node), aucune : le texte extrait n'en dépend pas.
// - plafond de surface des images (pi-M1) : pdf.js ne décode JAMAIS une image de plus de 16 millions de pixels (une
//   « bombe » de 20 000 × 20 000 tient en 50 Ko et ferait 1,6 Go une fois décodée) ; elle est retirée, comptée par
//   oversizedImages (checks.ts) et dite dans le rapport.
export const MAX_IMAGE_PIXELS = 16_000_000;
export const PDF_OPTIONS = {
  maxImageSize: MAX_IMAGE_PIXELS,
  disableFontFace: true,
  fontExtraProperties: true,
  enableXfa: false,
  useSystemFonts: false,
  stopAtErrors: false,
} as const;
