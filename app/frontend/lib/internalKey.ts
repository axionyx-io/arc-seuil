// Identifiant interne proposé d'après un nom (point 21 du 27/11) : minuscules sans accent, chiffres et « _ », commence
// par une lettre, 2 à 64 caractères — le format exigé par le serveur pour les types, champs, documents et rôles.
export const INTERNAL_KEY_PATTERN = "[a-z][a-z0-9_]{1,63}";

export function internalKeyFrom(name: string): string {
  let key = name
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "_")
    .replace(/^_+|_+$/g, "");
  if (!key) return "";
  if (!/^[a-z]/.test(key)) key = `k_${key}`;
  if (key.length < 2) key = `${key}_1`;
  return key.slice(0, 64).replace(/_+$/, "");
}
