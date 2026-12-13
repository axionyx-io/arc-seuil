// Règles conditionnelles du parcours (ADM-14) : l'écran `skip` est sauté quand la réponse au champ `field` vaut
// `equals`. Mêmes règles que VisitorType#active_flow côté serveur, qui les rejoue à l'enregistrement de l'arrivée.
export interface FlowRule {
  skip: string;
  field: string;
  equals: string | boolean;
}

export function skippedScreens(
  rules: readonly FlowRule[] | undefined,
  values: Readonly<Record<string, unknown>>,
): Set<string> {
  return new Set(
    (rules ?? []).filter((r) => r.field in values && values[r.field] === r.equals).map((r) => r.skip),
  );
}

export function activeFlow(
  flow: readonly string[],
  rules: readonly FlowRule[] | undefined,
  values: Readonly<Record<string, unknown>>,
): string[] {
  const skipped = skippedScreens(rules, values);
  return flow.filter((s) => !skipped.has(s));
}
