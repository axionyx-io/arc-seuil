// Onglet Apparence (V2-17 F) : gabarits proposés. Les 4 gabarits ont les mêmes zones (colonne/bandeau, scène, pied ;
// DECISIONS Axionyx 03h36) : changer de gabarit ne déplace aucun bloc, il n'en perd ni n'en ajoute aucun.
export type Template = "split" | "stack" | "centered" | "full_bleed";
export const TEMPLATES: Template[] = ["split", "stack", "centered", "full_bleed"];
