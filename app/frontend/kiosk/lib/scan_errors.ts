import { ApiError } from "@/lib/api";
// Refus d'une lecture à la borne (contrôle d'Axionyx du 28/11, 21h53 puis 22h16). Limite de débit de la tablette
// atteinte (429) : jamais « Adressez-vous à l'accueil » (le service n'est pas dégradé) mais « Patientez quelques
// secondes », affiché à CHAQUE 429 ; le contenu lu est gardé et réessayé seul UNE fois après le délai donné par le
// serveur (retry_after, délai restant de la fenêtre, plafonné à RETRY_CAP_S : avant la remise à l'accueil après 60 s
// sans geste), puis l'écran dit le résultat réel. Relance annulée si l'écran change ou si un autre contenu est lu.
// Refus du serveur (404) : le message de l'écran ; autre erreur : « Adressez-vous à l'accueil ».
export const WAIT_MS = 5000;
export const RETRY_CAP_S = 55;

export function isRateLimited(error: unknown): boolean {
  return error instanceof ApiError && error.status === 429;
}

export function scanFailure(error: unknown, t: (key: string) => string, notFoundKey: string): string {
  if (isRateLimited(error)) return t("kiosk.wait_seconds");
  if (error instanceof ApiError && error.status === 404) return t(notFoundKey);
  return t("kiosk.degraded");
}

// Délai avant la relance, en ms : retry_after de la réponse 429 (secondes), entre 1 s et RETRY_CAP_S, + 300 ms.
export function retryDelayMs(error: unknown): number {
  const seconds = Number(
    (error instanceof ApiError && (error.payload as { retry_after?: unknown } | null)?.retry_after) || 5,
  );
  return Math.min(RETRY_CAP_S, Math.max(1, Number.isFinite(seconds) ? seconds : 5)) * 1000 + 300;
}

// Une relance au plus, annulable (changement d'écran, autre contenu lu).
export function singleRetry() {
  let timer: ReturnType<typeof setTimeout> | undefined;
  return {
    schedule(run: () => void, delayMs: number) {
      clearTimeout(timer);
      timer = setTimeout(run, delayMs);
    },
    cancel() {
      clearTimeout(timer);
      timer = undefined;
    },
  };
}
