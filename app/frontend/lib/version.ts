// Identifiant technique du produit : le nom commercial vit dans la configuration Rails (CDC §2).
export const PRODUCT_ID = "seuil";

export function productLabel(brand: string | undefined): string {
  const trimmed = (brand ?? "").trim();
  return trimmed.length > 0 ? trimmed : PRODUCT_ID;
}
