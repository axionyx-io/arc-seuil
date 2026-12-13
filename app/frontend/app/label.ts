// Modèle d'étiquette d'un type de visiteur (REC-10) : champs imprimés, dans l'ordre ; le QR de sortie n'en fait pas
// partie (toujours imprimé). Un champ coché s'ajoute à la fin ; il reste au moins un champ.
export const LABEL_FIELDS = [
  "logo",
  "tenant",
  "name",
  "company",
  "host",
  "date",
  "visitor_type",
  "photo",
] as const;
export function moveLabelField(fields: readonly string[], index: number, delta: -1 | 1): string[] {
  const target = index + delta;
  const next = [...fields];
  if (target < 0 || target >= fields.length) return next;
  [next[index], next[target]] = [next[target], next[index]];
  return next;
}
export function toggleLabelField(fields: readonly string[], field: string): string[] {
  if (fields.includes(field)) return fields.length > 1 ? fields.filter((f) => f !== field) : [...fields];
  return [...fields, field];
}
