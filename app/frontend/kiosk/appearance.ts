// Part « appearance » de la publication (V2-17, ADR-0031) : ce que la tablette affiche de la mise en page publiée (ou du
// brouillon dans le jumeau du Studio). UNE seule logique pour les deux : la tablette réelle lit tenant.appearance servi
// par /kiosk/state ; le jumeau reçoit le brouillon et l'applique par le même chemin (design/appearance_part.ts).
// Tant qu'aucune version n'est publiée, appearance est absente : thème lu en direct, comme avant (lecture directe).
import type { KioskAppearance, KioskTheme } from "@/kiosk/types";
import { darkVariant, lightVariant, onColor } from "@/lib/contrast";

const HEX = /^#[0-9a-fA-F]{6}$/;

export function themeWithAppearance(
  theme: KioskTheme | undefined,
  appearance: KioskAppearance | null | undefined,
): KioskTheme | null {
  const primary = appearance?.layout?.theme?.primary;
  if (!appearance || !primary || !HEX.test(primary)) return theme ?? null;
  const base: KioskTheme = theme ?? { colors: {}, texts: {}, assets: {} };
  return { ...base, colors: { ...base.colors, primary } };
}

// Variantes de la couleur de marque (décision du 02/12 20h12 et contrôle F-B1) : la couleur reste telle quelle pour le
// bandeau et la colonne ; le bouton posé sur la carte claire prend primary_light (≥ 3:1, WCAG 1.4.11) et, en thème
// sombre, primary_dark (≥ 4,5:1). Choix de l'admin ou calcul servi ; recalculé ici seulement s'il manque. Sans mise en
// page publiée : aucune variable, la tablette reste exactement comme avant (aucune régression).
export function variantVars(
  appearance: KioskAppearance | null | undefined,
  primary: string,
): Record<string, string> {
  if (!appearance) return {};
  const light =
    (HEX.test(appearance.primary_light ?? "") && appearance.primary_light) ||
    lightVariant(primary) ||
    primary;
  const dark =
    (HEX.test(appearance.primary_dark ?? "") && appearance.primary_dark) || darkVariant(primary) || primary;
  return {
    "--primary-light": light,
    "--on-primary-light": onColor(light),
    "--primary-dark": dark,
    "--on-primary-dark": onColor(dark),
  };
}
