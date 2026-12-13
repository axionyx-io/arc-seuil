// Appels du back-office pour l'onglet « Parcours » (V2-14, E6), sur la forme EXACTE de App::Admin::JourneysController.
// Isolés ici : l'onglet ne lit que les fonctions et la vue locale (`typeView`) exportées.
import { api, ApiError } from "@/lib/api";
import type { JourneyDocument } from "@/lib/journey";
import type { TypeField } from "./model";

export interface JourneyError {
  key: string;
  details?: Record<string, unknown>;
}

type I18nText = Record<string, string | null | undefined> | null | undefined;

// Résumé d'une version figée (jamais son document).
export interface JourneyVersionSummary {
  id: string;
  number: number;
  sha256: string;
  frozen_at: string | null;
}

export interface JourneyDraft {
  document: JourneyDocument;
  sha256: string | null;
  updated_at: string | null;
}

export interface JourneyTypeRow {
  public_id: string;
  key: string;
  name_i18n: I18nText;
  // Champs non standard oui/non ou liste seulement (ceux qui peuvent mener un aiguillage).
  fields: {
    key: string;
    kind: "boolean" | "list";
    label_i18n: I18nText;
    options: { value: string; label_i18n: I18nText }[];
  }[];
  // Au moins un champ personnalisé affiché : sinon la tablette saute l'étape « Formulaire ».
  has_form_fields?: boolean;
  draft: JourneyDraft;
  latest_version: JourneyVersionSummary | null;
  // Rempli seulement si `site` est donné ; résumé SANS document (le document publié vient de la coquille).
  published_version: JourneyVersionSummary | null;
}

export interface JourneysIndex {
  steps: string[];
  facts: string[];
  visitor_types: JourneyTypeRow[];
}

// Vue locale d'un type : libellés dans la langue de l'interface (repli : fr, puis la première langue, puis la clé).
export interface JourneyTypeView {
  public_id: string;
  name: string;
  fields: TypeField[];
  formSkipped: boolean;
  draft: JourneyDraft;
  latest_version: JourneyVersionSummary | null;
  published_version: JourneyVersionSummary | null;
}

export function localized(text: I18nText, locale: string, fallback: string): string {
  if (!text) return fallback;
  return text[locale] || text.fr || Object.values(text).find((v) => !!v) || fallback;
}

export function typeView(row: JourneyTypeRow, locale: string): JourneyTypeView {
  return {
    public_id: row.public_id,
    name: localized(row.name_i18n, locale, row.key),
    fields: row.fields.map((f) => ({
      key: f.key,
      kind: f.kind,
      label: localized(f.label_i18n, locale, f.key),
      options: f.options.map((o) => ({ value: o.value, label: localized(o.label_i18n, locale, o.value) })),
    })),
    formSkipped: row.has_form_fields === false,
    draft: row.draft,
    latest_version: row.latest_version,
    published_version: row.published_version,
  };
}

const BASE = "/app/admin/journeys";
const path = (type: string, action: string) => `${BASE}/${encodeURIComponent(type)}/${action}`;

export async function listJourneys(site?: string): Promise<JourneysIndex> {
  const query = site ? `?site=${encodeURIComponent(site)}` : "";
  return api<JourneysIndex>(`${BASE}${query}`);
}

// Contrôle de concurrence du brouillon (revue E6-M2, décision Axionyx 23h03) : l'enregistrement et la reprise
// renvoient le jeton du brouillon LU ; si une autre session l'a changé entre-temps, le serveur répond 409
// { error: "stale", modified_by, modified_at } et n'écrit rien. Jeton = `base_sha256`, sha256 du brouillon lu
// (App::Admin::JourneysController, comparaison sous verrou de la ligne) ; nom et valeur isolés dans ce seul bloc.
export const DRAFT_TOKEN_PARAM = "base_sha256";
export type DraftToken = string | null;
export const draftToken = (draft: JourneyDraft): DraftToken => draft.sha256;

export interface StaleDraft {
  modified_by: string;
  modified_at: string;
}
export type DraftWrite =
  | { ok: true; draft: JourneyDraft }
  | { ok: false; errors: JourneyError[] }
  | { ok: false; stale: StaleDraft };

async function writeDraft(
  url: string,
  body: Record<string, unknown>,
  token: DraftToken,
): Promise<DraftWrite> {
  try {
    const result = await api<{ draft: JourneyDraft }>(url, {
      method: url.endsWith("/draft") ? "PATCH" : "POST",
      body: JSON.stringify({ ...body, [DRAFT_TOKEN_PARAM]: token }),
    });
    return { ok: true, draft: result.draft };
  } catch (error) {
    const stale = staleDraft(error);
    if (stale) return { ok: false, stale };
    const errors = journeyErrors(error);
    if (errors) return { ok: false, errors };
    throw error;
  }
}

// Enregistre le brouillon. Un parcours impossible est refusé (422) avec ses erreurs ; un brouillon changé ailleurs, 409 ;
// dans les deux cas rien n'est écrit.
export function saveDraft(
  type: string,
  document: JourneyDocument,
  token: DraftToken = null,
): Promise<DraftWrite> {
  return writeDraft(path(type, "draft"), { document }, token);
}

export async function validateJourney(type: string, document: JourneyDocument): Promise<JourneyError[]> {
  return (
    await api<{ errors: JourneyError[] }>(path(type, "validate"), {
      method: "POST",
      body: JSON.stringify({ document }),
    })
  ).errors;
}

// Versions figées du type, la plus récente d'abord.
export async function listVersions(type: string): Promise<JourneyVersionSummary[]> {
  return (await api<{ versions: JourneyVersionSummary[] }>(path(type, "versions"))).versions;
}

// Une version figée AVEC son document (pour « Comparer ») ; 404 si elle n'est pas une version figée du type.
export async function getVersion(
  type: string,
  version: string,
): Promise<JourneyVersionSummary & { document: JourneyDocument }> {
  return (
    await api<{ version: JourneyVersionSummary & { document: JourneyDocument } }>(
      `${path(type, "versions")}/${encodeURIComponent(version)}`,
    )
  ).version;
}

// Reprend une version figée comme brouillon (`version` = public_id de la version ; 404 si inconnue), avec le jeton
// du brouillon lu ; 422 si la version n'est plus valable avec les champs actuels du type, 409 si changé ailleurs.
export function restoreVersion(type: string, version: string, token: DraftToken = null): Promise<DraftWrite> {
  return writeDraft(path(type, "restore"), { version }, token);
}

// Réponse 409 « stale » (brouillon changé par une autre session), sinon null.
export function staleDraft(error: unknown): StaleDraft | null {
  if (!(error instanceof ApiError) || error.status !== 409) return null;
  const body = error.payload as { error?: unknown; modified_by?: unknown; modified_at?: unknown } | undefined;
  if (body?.error !== "stale") return null;
  return { modified_by: String(body.modified_by ?? ""), modified_at: String(body.modified_at ?? "") };
}

// Erreurs du validateur portées par une réponse 422, sinon null.
export function journeyErrors(error: unknown): JourneyError[] | null {
  if (!(error instanceof ApiError) || error.status !== 422) return null;
  const body = error.payload as { errors?: unknown } | undefined;
  return Array.isArray(body?.errors) ? (body!.errors as JourneyError[]) : [];
}
