// Schéma SeuilDoc (ADR-0030), dérivé de config/rich_text_schema.yml par `bin/rails seuil:rich_text:export`.
// Seule source des couleurs, polices, tailles, blocs intelligents et variables côté éditeur.
import schema from "@/lib/rich_text_schema.json";

export type Profile = "long" | "short" | "email" | "layout";

export interface RichNode {
  type: string;
  attrs?: Record<string, unknown>;
  content?: RichNode[];
  text?: string;
  marks?: { type: string; attrs?: Record<string, unknown> }[];
}

export interface RichDoc extends RichNode {
  type: "doc";
  content: RichNode[];
}

export const richTextSchema = schema as unknown as {
  version: number;
  limits: Record<string, number>;
  profiles: Record<
    Profile,
    {
      text_chars: number;
      blocks: string[];
      marks: string[];
      inline: string[];
      // Restrictions facultatives (profil « layout ») : attributs de textStyle permis, mise en forme des paragraphes.
      text_style?: string[];
      block_attrs?: boolean;
    }
  >;
  colors: Record<string, string>;
  highlights: Record<string, string>;
  fonts: Record<string, { label: string; css: string }>;
  sizes: Record<string, number>;
  align: string[];
  indent: number[];
  width: number[];
  smart_blocks: Record<string, { templates: string[] }>;
  variables: Record<string, { sample: string }>;
  contexts: Record<string, string[]>;
};

export function emptyDoc(): RichDoc {
  return { type: "doc", content: [{ type: "paragraph" }] };
}

// Exemples de la SESSION (geste final du 08/12) : l'entité et son site par défaut remplacent les exemples fixes du schéma
// (« Acme SA », « Siège de Lausanne ») ; jamais le nom d'une autre entité dans le menu Données. Posés au démarrage du
// back-office (entrypoints/app.ts) ; personnes et date gardent les exemples fictifs du schéma.
const sessionSamples: Record<string, string> = {};

export function setSessionSamples(values: Record<string, string | null | undefined>): void {
  for (const [key, value] of Object.entries(values)) {
    if (value) sessionSamples[key] = value;
    else delete sessionSamples[key];
  }
}

export function variableSample(key: string): string {
  return sessionSamples[key] ?? richTextSchema.variables[key]?.sample ?? key;
}

// Import PDF (point 16) proposé dans chaque éditeur riche du point 15 (CDC §16 E1), JAMAIS dans le bloc « Texte » du
// gabarit (profil « layout », 280 caractères : alignement et taille hors profil perdus sans message ; Axionyx 08h22).
// Chaîne et non Profile : le profil « layout » n'est pas encore dans tous les arbres (assemblage V2 du 08/12).
export function importsPdf(profile: string): boolean {
  return profile !== "layout";
}

export function contextVariables(context: string): string[] {
  return richTextSchema.contexts[context] ?? [];
}

// Attribut de textStyle (color, font, size) permis par le profil ; tous par défaut, comme RichText::Document.
export function styleAllowed(profile: Profile, attr: string): boolean {
  const p = richTextSchema.profiles[profile];
  return p.marks.includes("textStyle") && (p.text_style ?? ["color", "font", "size"]).includes(attr);
}

// Alignement et retrait des paragraphes permis par le profil (défaut : oui).
export function blockAttrsAllowed(profile: Profile): boolean {
  return richTextSchema.profiles[profile].block_attrs !== false;
}

export function allows(profile: Profile, type: string): boolean {
  const p = richTextSchema.profiles[profile];
  return p.blocks.includes(type) || p.marks.includes(type) || p.inline.includes(type);
}

// Texte visible d'un document (longueur, état « vide » d'une langue).
export function plainText(node: RichNode): string {
  if (node.type === "text") return node.text ?? "";
  if (node.type === "variable") return "•";
  if (node.type === "hardBreak") return "\n";
  const inner = (node.content ?? []).map(plainText).join("");
  return node.type === "paragraph" || node.type === "heading" ? `${inner}\n` : inner;
}

// Jugement unique du « vide », partagé avec Ruby (RichText::Document#blank?, clé blank du schéma) : aucune image ni bloc
// intelligent, et plus aucun caractère une fois retirés les blancs Unicode et les invisibles. Un tableau compte par son texte.
const blankPattern = new RegExp(
  `[\\p{White_Space}${(schema as { blank: { invisible: string[] } }).blank.invisible.map((hex) => `\\u{${hex}}`).join("")}]`,
  "gu",
);
export function isBlankText(text: string): boolean {
  return text.replace(blankPattern, "") === "";
}
export function isBlank(doc: RichDoc | null | undefined): boolean {
  if (!doc) return true;
  const hasObject = JSON.stringify(doc).match(/"type":"(image|smartBlock)"/);
  return !hasObject && isBlankText(plainText(doc));
}

// Même forme générale de document (types des blocs de premier niveau) : sert « structure différente » entre langues.
export function outline(doc: RichDoc | null | undefined): string {
  return (doc?.content ?? []).map((n) => n.type + (n.attrs?.level ?? "")).join(",");
}
