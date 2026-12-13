// Part « texts » du jumeau (V2 point 15, contrat du jumeau et de la publication §5) : le brouillon poussé par l'onglet
// « Textes » du Studio remplace les textes servis de l'entité affichée. Aucune écriture.
//   { site: { <clé>: { <langue>: texte brut } }, site_html: { <clé>: { <langue>: HTML du rendu serveur } } }
// Posé comme la tablette le lit (contrat Axionyx 08/12 03h32) : theme.texts / theme.texts_html pour l'accueil
// et l'au revoir, site_texts / site_texts_html pour le lieu d'attente, les consignes et la consigne de badge.
import { registerDesignPart } from "@/kiosk/design/parts";
import type { KioskTenant, Translations } from "@/kiosk/types";

type ByKey = Partial<Record<string, Translations>>;
const THEME_KEYS = ["welcome", "farewell"];
const SITE_KEYS = ["waiting_area", "instructions", "badge_instructions"];

function pick(source: ByKey | undefined, keys: string[]): ByKey {
  return Object.fromEntries(keys.map((key) => [key, source?.[key] ?? {}]));
}

// Champs *_html : ajoutés à l'état de la tablette par le point 15 (texte brut toujours lu à côté).
type WithHtml = KioskTenant & {
  site_texts_html?: ByKey;
  theme?: NonNullable<KioskTenant["theme"]> & { texts_html?: ByKey };
};

export function applyTextsPart(tenant: KioskTenant, part: unknown): KioskTenant {
  const draft = part as { site?: ByKey; site_html?: ByKey } | null;
  if (!draft?.site || typeof draft.site !== "object") return tenant;
  const html = draft.site_html ?? {};
  const shown = tenant as WithHtml;
  const theme = shown.theme ?? { colors: tenant.colors ?? {}, texts: {}, assets: {} };
  const result: WithHtml = {
    ...shown,
    theme: {
      ...theme,
      texts: { ...theme.texts, ...pick(draft.site, THEME_KEYS) },
      texts_html: { ...theme.texts_html, ...pick(html, THEME_KEYS) },
    },
    site_texts: { ...tenant.site_texts, ...pick(draft.site, SITE_KEYS) },
    site_texts_html: { ...shown.site_texts_html, ...pick(html, SITE_KEYS) },
  };
  return result;
}

registerDesignPart("texts", applyTextsPart);
