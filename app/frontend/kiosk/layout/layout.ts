// Moteur de rendu des gabarits et zones (V2-17 F, décision Axionyx 03/12 01h56) : à partir de la part « appearance »
// publiée (tablette) ou du brouillon (jumeau du Studio), répartit les blocs du document dans les zones du gabarit de
// l'orientation courante. Fonction pure, partagée par la tablette et le jumeau : même entrée, même rendu.
// Le serveur valide déjà le document (KioskLayoutDocument, schéma fermé) ; ici, on ne fait jamais confiance : bloc
// inconnu ignoré, zone absente vide, et les blocs OBLIGATOIRES (actions, langue, confidentialité) toujours rendus (repli :
// zone principale), pour qu'un document ancien ou abîmé ne prive jamais le visiteur d'arriver ou de partir.

export type Orientation = "landscape" | "portrait";
export type Template = "split" | "stack" | "centered" | "full_bleed";
export type ZoneName = "aside" | "main" | "footer";
export type BlockKind =
  | "logo"
  | "title"
  | "text"
  | "image"
  | "actions"
  | "language"
  | "privacy_link"
  | "site_name"
  | "clock"
  | "spacer";

export interface LayoutBlock {
  id: string;
  kind: BlockKind;
  props: {
    align?: "start" | "center" | "end";
    size?: "s" | "m" | "l";
    emphasis?: "normal" | "strong";
    asset?: string;
  };
  text?: Partial<Record<string, string>>;
}

export interface LayoutDocument {
  schema: number;
  theme?: { radius?: string; font_scale?: string; [key: string]: unknown };
  blocks?: unknown;
  orientations?: Partial<
    Record<Orientation, { template?: string; zones?: Partial<Record<string, unknown>> }>
  >;
}

export interface Arranged {
  template: Template;
  zones: Record<ZoneName, LayoutBlock[]>;
}

// Mêmes zones pour les 4 gabarits (DECISIONS Axionyx 03h36 : la maquette coquille 4659ccb2 fait foi) : « aside » est la
// colonne, le bandeau ou l'en-tête centré selon le gabarit ; seul le CSS change.
const ZONE_NAMES: ZoneName[] = ["aside", "main", "footer"];
const TEMPLATES: Record<Template, ZoneName[]> = {
  split: ZONE_NAMES,
  stack: ZONE_NAMES,
  centered: ZONE_NAMES,
  full_bleed: ZONE_NAMES,
};
const KINDS = new Set<BlockKind>([
  "logo",
  "title",
  "text",
  "image",
  "actions",
  "language",
  "privacy_link",
  "site_name",
  "clock",
  "spacer",
]);
export const REQUIRED: BlockKind[] = ["actions", "language", "privacy_link"];

function isBlock(value: unknown): value is LayoutBlock {
  if (typeof value !== "object" || value === null) return false;
  const block = value as Partial<LayoutBlock>;
  return typeof block.id === "string" && typeof block.kind === "string" && KINDS.has(block.kind as BlockKind);
}

export function arrange(
  document: LayoutDocument | null | undefined,
  orientation: Orientation,
): Arranged | null {
  if (!document || document.schema !== 1) return null;
  const layout = document.orientations?.[orientation];
  const template = layout?.template as Template | undefined;
  if (!template || !(template in TEMPLATES)) return null;
  const blocks = (Array.isArray(document.blocks) ? document.blocks : []).filter(isBlock);
  const byId = new Map(blocks.map((block) => [block.id, { ...block, props: block.props ?? {} }]));
  const zones: Record<ZoneName, LayoutBlock[]> = { aside: [], main: [], footer: [] };
  const placed = new Set<string>();
  for (const zone of TEMPLATES[template]) {
    const ids = layout?.zones?.[zone];
    if (!Array.isArray(ids)) continue;
    for (const id of ids) {
      const block = typeof id === "string" ? byId.get(id) : undefined;
      if (!block || placed.has(block.id)) continue;
      placed.add(block.id);
      zones[zone].push(block);
    }
  }
  // Repli des obligatoires : jamais une tablette sans arrivée/départ, sans langue ni confidentialité.
  for (const kind of REQUIRED) {
    if (Object.values(zones).some((list) => list.some((block) => block.kind === kind))) continue;
    const block = blocks.find((b) => b.kind === kind) ?? { id: `auto-${kind}`, kind, props: {} };
    (kind === "actions" ? zones.main : zones.footer).push({ ...block, props: block.props ?? {} });
  }
  return { template, zones };
}

// Thème de la mise en page : valeurs fermées, traduites en variables CSS (posées par CSSOM, jamais en attribut style).
const RADIUS: Record<string, string> = { none: "0px", s: "8px", m: "16px", l: "24px" };
const FONT_SCALE: Record<string, string> = { s: "0.92", m: "1", l: "1.12" };

export function layoutVars(document: LayoutDocument | null | undefined): Record<string, string> {
  const theme = document?.theme ?? {};
  return {
    "--kiosk-radius": RADIUS[String(theme.radius)] ?? RADIUS.m!,
    "--kiosk-font-scale": FONT_SCALE[String(theme.font_scale)] ?? FONT_SCALE.m!,
  };
}

export function blockText(block: LayoutBlock, locale: string, fallback = ""): string {
  const text = block.text ?? {};
  return text[locale] || text.fr || text.de || text.en || fallback;
}
