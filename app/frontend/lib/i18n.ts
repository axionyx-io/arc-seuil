import { createI18n } from "vue-i18n";

// Langues de l'interface = fichiers présents dans app/frontend/locales (KIO-02, CDC « ajout d'une langue par simple
// fichier de traduction » ; audit de recette du 17/11) : aucune liste à tenir à jour. Côté serveur, la même règle lit
// config/locales/<code>.yml (config/application.rb). Le nom de chaque langue est dans son propre fichier
// (« language_name »). Le français (langue par défaut) d'abord, puis l'ordre alphabétique. docs/developpement.md.
type Messages = Record<string, unknown>;
const files = import.meta.glob<{ default: Messages }>("../locales/*.json", { eager: true });

export const DEFAULT_LOCALE = "fr";

// Un fichier n'est une langue que si son NOM ENTIER est un code de deux lettres (« it.json ») : jamais
// « devise.en.json », « app.json » ni « fr-CH.json ». Même règle côté serveur : lib/seuil/locales.rb (G5 de 9f9e0094).
export function localeFromPath(path: string): string | undefined {
  return /(?:^|\/)([a-z]{2})\.json$/.exec(path)?.[1];
}

export const messages: Record<string, Messages> = Object.fromEntries(
  Object.entries(files)
    .map(([path, module]) => [localeFromPath(path), module.default] as const)
    .filter((entry): entry is readonly [string, Messages] => entry[0] !== undefined),
);

export const SUPPORTED_LOCALES: readonly string[] = Object.keys(messages).sort((a, b) =>
  a === DEFAULT_LOCALE ? -1 : b === DEFAULT_LOCALE ? 1 : a.localeCompare(b),
);
export type Locale = string;

export function isLocale(value: unknown): value is Locale {
  return typeof value === "string" && SUPPORTED_LOCALES.includes(value);
}

// Nom d'une langue écrit dans cette langue (« Deutsch »), lu dans son fichier ; le code à défaut.
export function languageName(locale: string): string {
  const name = messages[locale]?.language_name;
  return typeof name === "string" && name ? name : locale;
}

// Aucune date ne passe par d() de vue-i18n : elle rendait « en » au format américain et dans le fuseau du navigateur.
// Toute date affichée passe par lib/datetime (lib/datetime-all-views.spec.ts).

export function createAppI18n(locale: string | undefined, fallback: Locale = DEFAULT_LOCALE) {
  const chosen: Locale = isLocale(locale) ? locale : fallback;
  // Langues connues à l'exécution seulement (fichiers découverts) : vue-i18n ne peut pas en tirer de schéma typé ; la
  // parité des clés entre langues est vérifiée par lib/locales.spec.ts et i18n-tasks.
  return createI18n({ legacy: false, locale: chosen, fallbackLocale: fallback, messages: messages as never });
}
