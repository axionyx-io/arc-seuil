// Garde de toute la suite Vitest (lot du 11/12, item 3) : une clé de traduction introuvable ([intlify] Not found …)
// fait ÉCHOUER l'exemple qui l'a demandée, au lieu d'un avertissement noyé dans la sortie (« visit.arrived »,
// « label_fields.visitor_name » passaient vert). Branchée par vitest.config.ts (setupFiles).
import { afterEach } from "vitest";

const MISSING = /^\[intlify\] Not found '([^']+)' key in '([^']+)' locale messages/;
const missing: string[] = [];
const warn = console.warn.bind(console);

console.warn = (...args: unknown[]) => {
  const match = MISSING.exec(String(args[0]));
  if (match) missing.push(`${match[1]} (${match[2]})`);
  warn(...args);
};

// Rend et vide les clés introuvables relevées depuis le dernier exemple (témoin : intlify-guard.spec.ts).
export function takeMissingIntlifyKeys(): string[] {
  return missing.splice(0);
}

afterEach(() => {
  const keys = takeMissingIntlifyKeys();
  if (keys.length) throw new Error(`clé(s) de traduction introuvable(s) : ${[...new Set(keys)].join(", ")}`);
});
