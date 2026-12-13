// Garde de toute la suite Vitest (lot du 11/12, item 4) : tout avertissement de Vue ([Vue warn]) ou de Vue Router
// ([Vue Router warn]) fait ÉCHOUER l'exemple qui l'a produit. Il y en avait 2 432 (injection "Symbol(pinia)" depuis
// getActivePinia() dans un setup, "Symbol(router)" et RouterLink d'écrans montés sans router) et 6 « No active route
// record ». Branchée par vitest.config.ts (setupFiles). Témoin : vue-warn-guard.spec.ts.
import { afterEach } from "vitest";

const VUE_WARNING = /^\[Vue (Router )?warn\]: (.*)/s;
const warnings: string[] = [];
const warn = console.warn.bind(console);

console.warn = (...args: unknown[]) => {
  const match = VUE_WARNING.exec(String(args[0]));
  if (match) warnings.push(String(args[0]).split("\n")[0]);
  warn(...args);
};

// Rend et vide les avertissements relevés depuis le dernier exemple.
export function takeVueWarnings(): string[] {
  return warnings.splice(0);
}

afterEach(() => {
  const found = takeVueWarnings();
  if (found.length) throw new Error(`avertissement(s) de Vue : ${[...new Set(found)].join(" | ")}`);
});
