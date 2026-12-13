// Réduction d'une photo de document avant l'envoi (VIS-13) : une photo de téléphone (24 à 50 Mpx, souvent plus de 5 Mo)
// est redessinée sur un canvas, 2400 pixels de côté au plus, en JPEG, pour tenir sous la limite de 5 Mo du CDC. Le
// serveur ré-encode de toute façon chaque image et en retire les métadonnées ; la page ne fait qu'éviter un refus. Un
// PDF, une image déjà petite ou un navigateur qui ne sait pas décoder l'image : fichier envoyé tel quel.
export const SHRINK_MAX_SIDE = 2400;
const QUALITY = 0.85;

// Dimensions cibles (proportions gardées), ou null si l'image tient déjà dans le côté maximal.
export function targetSize(
  width: number,
  height: number,
  maxSide = SHRINK_MAX_SIDE,
): { width: number; height: number } | null {
  const side = Math.max(width, height);
  if (side <= maxSide) return null;
  const ratio = maxSide / side;
  return { width: Math.max(1, Math.round(width * ratio)), height: Math.max(1, Math.round(height * ratio)) };
}

export function isShrinkable(file: File): boolean {
  return file.type === "image/jpeg" || file.type === "image/png";
}

export async function shrinkImage(file: File, maxBytes: number, maxSide = SHRINK_MAX_SIDE): Promise<File> {
  if (!isShrinkable(file) || typeof createImageBitmap !== "function") return file;
  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(file, { imageOrientation: "from-image" });
  } catch {
    return file;
  }
  const size = targetSize(bitmap.width, bitmap.height, maxSide);
  if (!size && file.size <= maxBytes) {
    bitmap.close();
    return file;
  }
  const target = size ?? { width: bitmap.width, height: bitmap.height };
  const canvas = document.createElement("canvas");
  canvas.width = target.width;
  canvas.height = target.height;
  const context = canvas.getContext("2d");
  if (!context) {
    bitmap.close();
    return file;
  }
  // Fond blanc d'abord (revue d0809a2) : le JPEG n'a pas de transparence, un PNG transparent sortirait sur fond noir.
  context.fillStyle = "#ffffff";
  context.fillRect(0, 0, target.width, target.height);
  context.drawImage(bitmap, 0, 0, target.width, target.height);
  bitmap.close();
  const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, "image/jpeg", QUALITY));
  if (!blob) return file;
  return new File([blob], file.name.replace(/\.(png|jpe?g)$/i, "") + ".jpg", { type: "image/jpeg" });
}
