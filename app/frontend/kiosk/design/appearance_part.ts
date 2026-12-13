// Applicateur de la part « appearance » pour le jumeau du Studio (contrat du jumeau et de la publication §5) : le brouillon reçu
// remplace la part publiée de l'entité affichée ; le rendu passe ensuite par themeWithAppearance, comme sur la tablette.
import { registerDesignPart } from "@/kiosk/design/parts";
import type { KioskAppearance } from "@/kiosk/types";

// Logo et fond : ceux du brouillon (la fiche, design_assets servi en mode design seulement), jamais ceux de la version.
registerDesignPart("appearance", (tenant, part) => ({
  ...tenant,
  appearance: part as KioskAppearance,
  theme:
    tenant.design_assets && tenant.theme ? { ...tenant.theme, assets: tenant.design_assets } : tenant.theme,
}));
