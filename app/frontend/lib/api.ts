// Appels JSON vers Rails, même origine : jeton CSRF de la page, cookies de session, erreurs typées.
import replayGetExclusions from "./replay_get_exclusions.json";

export class ApiError extends Error {
  constructor(
    public readonly status: number,
    public readonly payload: unknown,
    // En-tête Retry-After de la réponse, en secondes (429, 503), quand le serveur le donne.
    public readonly retryAfter?: number,
  ) {
    super(`HTTP ${status}`);
  }
}

// Réponse perdue en route (relecture d'Axionyx du 28/11 : PATCH enregistré par le serveur, réponse jamais reçue par le
// navigateur) : ni un refus ni une erreur du serveur ; l'écran ne doit pas affirmer « erreur ».
export class NetworkError extends Error {}
// Rejeu par LISTE BLANCHE de chemins prouvés idempotents, jamais par méthode : un
// second envoi identique y rend le même état et le même code, sans effet doublé (journal, e-mail, notification…), prouvé
// par spec/requests/app/replay_idempotence_spec.rb. Les 30 routes PATCH/PUT ont été inventoriées une à une.
// Les lectures GET suivent la règle inverse (décision
// d'Axionyx du 28/11, b) : rejouées une fois, sauf exclusion prouvée (GET_EXCLUSIONS ci-dessous).
const REPLAYABLE: Array<(path: string, init: RequestInit) => boolean> = [
  // Fiche du site en JSON sans bloc Wi-Fi (le Wi-Fi est journalisé à chaque envoi ; les plans et logos sont des fichiers).
  (path, init) =>
    init.method === "PATCH" &&
    /^\/app\/admin\/sites\/[^/]+$/.test(path) &&
    typeof init.body === "string" &&
    !("wifi" in (JSON.parse(init.body) as object)),
  (path, init) => init.method === "PATCH" && path === "/app/admin/tenant",
  // Lecture GET (décision d'Axionyx du 28/11, b : GET /app/hosts?q=… servi en ~100 ms, réponse jamais reçue, nginx 499).
  (path, init) => replayableGet(path, init),
];

// Lectures GET jamais rejouées : elles journalisent (Seuil::Audit.record : liste de surveillance, cross_tenant.read,
// exports, étiquettes, photos…) ou ont un autre effet de bord (lien consommé, session ouverte, lignes créées à la première
// lecture). Motifs dans replay_get_exclusions.json, source unique lue aussi par spec/requests/replay_get_exclusions_spec.rb,
// qui énumère toutes les routes GET de /app, /api/v1, /kiosk, /visit et rougit si une route à effet n'y est pas.
const GET_EXCLUSIONS = replayGetExclusions.exclusions.map(({ pattern }) => new RegExp(pattern));

// Chemin comparé aux motifs : sans la requête ni l'extension de format (/app/emergency.pdf?offline=1 → /app/emergency).
function routePath(path: string): string {
  return new URL(path, "http://seuil.invalid").pathname.replace(/\.[a-z0-9]+$/i, "");
}

function replayableGet(path: string, init: RequestInit): boolean {
  if ((init.method ?? "GET").toUpperCase() !== "GET") return false;
  const route = routePath(path);
  return !GET_EXCLUSIONS.some((pattern) => pattern.test(route));
}

// Vrai si une requête perdue en route serait rejouée une fois par api() (écriture de la liste blanche, ou lecture GET
// hors liste d'exclusion) : un écran peut ainsi proposer « Réessayer » sans dupliquer la règle.
export function replayable(path: string, init: RequestInit = {}): boolean {
  return REPLAYABLE.some((rule) => rule(path, init));
}

// Message d'une réponse perdue, posé par chaque application dans sa langue (setLostResponseMessage).
let lostResponseMessage: string | undefined;
export function setLostResponseMessage(message: string) {
  lostResponseMessage = message;
}

// Refus par débit (429, lot RELIQUAT R1, relecture2 09/12 09:50Z : PATCH d'une visite refusé, écran « Une erreur est
// survenue. ») : « trop de tentatives, réessayez dans N min », N tiré de la réponse du serveur (retry_after du corps,
// sinon l'en-tête Retry-After), jamais inventé ; sans délai donné, le message sans durée. Posé par chaque application
// dans sa langue (setThrottledMessage).
let throttledMessage: ((minutes: number | undefined) => string) | undefined;
export function setThrottledMessage(message: ((minutes: number | undefined) => string) | undefined) {
  throttledMessage = message;
}

// Délai donné par le serveur pour un 429, en minutes entières arrondies au-dessus ; undefined s'il n'en donne pas.
export function retryAfterMinutes(error: ApiError): number | undefined {
  const body = (error.payload as { retry_after?: unknown } | null)?.retry_after;
  const seconds = typeof body === "number" && Number.isFinite(body) && body > 0 ? body : error.retryAfter;
  return seconds !== undefined && seconds > 0 ? Math.max(1, Math.ceil(seconds / 60)) : undefined;
}

// Retry-After en secondes (forme « delta-seconds » seulement ; une date HTTP n'est pas lue).
function retryAfterHeader(response: Response): number | undefined {
  const value = response.headers?.get("retry-after")?.trim();
  return value && /^\d+$/.test(value) ? Number(value) : undefined;
}

// Réponse 401 : le kiosque y rouvre l'écran d'activation (borne révoquée
// pendant le parcours), au lieu d'un message d'erreur ; posé par chaque application qui le veut (setUnauthorizedHandler).
let unauthorizedHandler: (() => void) | undefined;
export function setUnauthorizedHandler(handler: (() => void) | undefined) {
  unauthorizedHandler = handler;
}

// En-têtes ajoutés à chaque appel (ex. jeton d'aperçu du kiosque, ADM-08).
export const defaultHeaders: Record<string, string> = {};
function csrfToken(): string | undefined {
  return document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content;
}

export async function api<T>(path: string, init: RequestInit = {}): Promise<T> {
  const headers = new Headers(init.headers);
  for (const [name, value] of Object.entries(defaultHeaders))
    if (!headers.has(name)) headers.set(name, value);
  headers.set("Accept", "application/json");
  // FormData (fichiers) : le navigateur pose lui-même le Content-Type multipart et sa frontière.
  if (init.body && !(init.body instanceof FormData) && !headers.has("Content-Type"))
    headers.set("Content-Type", "application/json");
  const token = csrfToken();
  if (token && init.method && init.method !== "GET") headers.set("X-CSRF-Token", token);
  const send = () => fetch(path, { credentials: "same-origin", ...init, headers });
  let response: Response;
  try {
    response = await send();
  } catch (error) {
    if (!(error instanceof TypeError)) throw error;
    // Écriture prouvée idempotente ou lecture sans effet : rejouée une fois ; si la première est passée, la seconde
    // confirme le même état.
    if (!replayable(path, init)) throw new NetworkError(error.message);
    try {
      response = await send();
    } catch (again) {
      throw again instanceof TypeError ? new NetworkError(again.message) : again;
    }
  }
  if (response.status === 401) unauthorizedHandler?.();
  const text = await response.text();
  const payload = text ? JSON.parse(text) : null;
  if (!response.ok) throw new ApiError(response.status, payload, retryAfterHeader(response));
  return payload as T;
}

// Message lisible d'une erreur d'appel : détails de validation (422) ou message générique. `notFound` (écrans d'une
// fiche) : une 404 dit « introuvable » sans dire si la fiche existe dans une autre entité (même réponse dans les deux cas).
export function errorMessage(
  error: unknown,
  fallback: string,
  forbidden: string,
  notFound?: string,
  lost: string | undefined = lostResponseMessage,
  throttled: ((minutes: number | undefined) => string) | undefined = throttledMessage,
): string {
  if (error instanceof NetworkError && lost) return lost;
  if (error instanceof ApiError) {
    if (error.status === 403) return forbidden;
    if (error.status === 429 && throttled) return throttled(retryAfterMinutes(error));
    if (error.status === 404 && notFound) return notFound;
    const details = (error.payload as { details?: string[] } | null)?.details;
    if (error.status === 422 && details?.length) return details.join(" ");
    // Refus nommé par champ ({ fields: { video: "Type de fichier non accepté." } }) : le texte du serveur, jamais le
    // message générique (démo 272f0f55, relecture2 17h53 : vidéo de sécurité refusée, écran « Une erreur est survenue. »).
    const fields = (error.payload as { fields?: unknown } | null)?.fields;
    if (error.status === 422 && fields && typeof fields === "object" && !Array.isArray(fields)) {
      const texts = Object.values(fields).filter(
        (v): v is string => typeof v === "string" && v.trim() !== "",
      );
      if (texts.length) return texts.join(" ");
    }
  }
  return fallback;
}
