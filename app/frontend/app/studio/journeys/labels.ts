// Libellés en clair de la ligne du parcours (stations, aiguillages, voies), dans la langue du back-office.
import type { JourneyCondition, JourneyValue } from "@/lib/journey";
import { find, type Line, type LineItem, type TypeField } from "./model";

type T = (key: string, values?: Record<string, unknown>) => string;

export interface TwinHandle {
  push: (part: string, draft: unknown) => void;
  show: (screen: string) => void;
  play: () => void;
}

export function stepLabel(t: T, step: string): string {
  return t(`app.journeys.steps.${step}`);
}

export function conditionLabel(t: T, condition: JourneyCondition, fields: readonly TypeField[]): string {
  if (condition.source === "fact") return t(`app.journeys.facts.${condition.fact}`);
  return fields.find((f) => f.key === condition.field)?.label ?? condition.field;
}

export function valueLabel(
  t: T,
  condition: JourneyCondition,
  value: JourneyValue,
  fields: readonly TypeField[],
): string {
  if (typeof value === "boolean") return t(value ? "app.journeys.yes" : "app.journeys.no");
  if (condition.source === "fact" && condition.fact === "locale") return t(`app.journeys.locales.${value}`);
  const field = condition.source === "answer" ? fields.find((f) => f.key === condition.field) : undefined;
  return field?.options.find((o) => o.value === value)?.label ?? String(value);
}

// « Si Travaux en hauteur = Oui »
export function laneSentence(
  t: T,
  condition: JourneyCondition,
  value: JourneyValue,
  fields: readonly TypeField[],
): string {
  return t("app.journeys.lane_if", {
    question: conditionLabel(t, condition, fields),
    value: valueLabel(t, condition, value, fields),
  });
}

export function itemLabel(t: T, item: LineItem, fields: readonly TypeField[]): string {
  return item.kind === "step"
    ? stepLabel(t, item.step)
    : t("app.journeys.branch_label", { question: conditionLabel(t, item.condition, fields) });
}

// Réglage résumé sous la station (documents à signer).
export function itemSummary(t: T, item: LineItem): string {
  if (item.kind !== "step" || item.step !== "policy") return "";
  const documents = Array.isArray(item.settings?.documents) ? (item.settings!.documents as string[]) : [];
  return documents.length
    ? documents.map((d) => t(`app.journeys.documents.${d}`)).join(", ")
    : t("app.journeys.documents_all");
}

// Phrase d'une erreur du validateur (journey.errors.<code>, Journey::Validator) : chaque détail est dit en clair —
// step (étape), node (station de la ligne, sinon son identifiant), field (question du type), value (Oui/Non, option),
// max (nombre). Clé inconnue : phrase « mal formé », jamais une clé brute.
export function errorSentence(
  t: T,
  error: { key: string; details?: Record<string, unknown> },
  context: { fields?: readonly TypeField[]; line?: Line; exists?: (key: string) => boolean } = {},
): string {
  const fields = context.fields ?? [];
  const details: Record<string, unknown> = { ...(error.details ?? {}) };
  if (typeof details.step === "string") details.step = stepLabel(t, details.step);
  if (typeof details.node === "string") {
    const item = context.line ? find(context.line, details.node) : undefined;
    details.node = item ? itemLabel(t, item, fields) : details.node;
  }
  const field = typeof details.field === "string" ? fields.find((f) => f.key === details.field) : undefined;
  if (field) details.field = field.label;
  if (typeof details.value === "string") {
    const raw = details.value;
    const option = (field ? [field] : fields).flatMap((f) => f.options).find((o) => o.value === raw);
    details.value =
      raw === "true"
        ? t("app.journeys.yes")
        : raw === "false"
          ? t("app.journeys.no")
          : (option?.label ?? raw);
  }
  const key = context.exists && !context.exists(error.key) ? "journey.errors.malformed" : error.key;
  return t(key, details);
}
