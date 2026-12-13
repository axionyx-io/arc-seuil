// Images d'un contenu riche (ADR-0030 §4) : envoyées au serveur, qui les vérifie (octets, dimensions), les réencode
// et rend leur référence { asset, sha256 } ; l'URL n'est que pour l'affichage dans l'éditeur (route authentifiée).
import { ApiError, api } from "@/lib/api";

// Plafond d'une image, égal à RichTextAsset::MAX_BYTES (5 Mio ; vérifié par
// spec/requests/app/admin/rich_text_image_refusal_spec.rb) : contrôlé dans le navigateur AVANT l'envoi, pour qu'une photo
// de téléphone trop lourde soit dite « trop lourde » sans envoyer des dizaines de Mo.
export const MAX_IMAGE_BYTES = 5 * 1024 * 1024;

export interface RichAsset {
  asset: string;
  sha256: string;
  url: string;
}

export async function uploadRichImage(file: Blob, filename = "image.png"): Promise<RichAsset> {
  const body = new FormData();
  body.append("image", file, filename);
  return (await api<{ asset: RichAsset }>("/app/admin/rich_text/assets", { method: "POST", body })).asset;
}

// Message d'un refus d'image selon le code du serveur (l10, Axionyx 03h53) : jamais un code technique, et jamais « pas
// une image valide » pour une vraie photo trop lourde ou trop grande. Les limites écrites dans les messages sont celles
// du serveur (RichTextAsset::MAX_BYTES, ImageBudget::MAX_SIDE), vérifiées par spec/requests/app/admin/rich_text_image_refusal_spec.rb.
export function imageRefusalKey(error: unknown): string {
  if (error instanceof ApiError) {
    // 413 : plafond des requêtes (Seuil::BodyLimit, 6 Mio), qui répond AVANT le contrôleur (geste de c6843e1f, MAJEUR).
    if (error.status === 413) return "app.rich_text.errors.image_too_large";
    if (error.status === 503) return "app.rich_text.errors.busy";
    const details = (error.payload as { details?: string[] } | null)?.details ?? [];
    if (details.includes("rich_text.image_too_large")) return "app.rich_text.errors.image_too_large";
    if (details.includes("rich_text.image_dimensions")) return "app.rich_text.errors.image_dimensions";
    if (error.status === 422) return "app.rich_text.image_invalid";
  }
  return "app.rich_text.errors.image_upload";
}
