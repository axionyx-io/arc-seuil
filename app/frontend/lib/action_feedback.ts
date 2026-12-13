import { reactive } from "vue";
import { useI18n } from "vue-i18n";
import { errorMessage } from "@/lib/api";

// Retour visible À L'ENDROIT DU CLIC pour toute action qui écrit (ordre d'Axionyx du 28/11 :
// « Générer un code », « Renvoyer l'invitation », « Émettre un badge » sans confirmation visible). Une action porte une
// clé (« issue:<borne> ») ; <ActionFeedback :feedback="fb" at="issue:<borne>" /> posé à côté du bouton affiche le succès
// (role="status") ou l'échec (role="alert") de la DERNIÈRE action de l'écran, et rien ailleurs.
export interface FeedbackState {
  key: string | null;
  kind: "ok" | "error" | null;
  text: string;
}
export interface ActionFeedbackApi {
  state: FeedbackState;
  // Rend le résultat de l'action, ou null si elle a échoué (un succès sans corps rend aussi null : pour savoir seulement
  // si l'action a réussi, attempt).
  run<T>(
    key: string,
    action: () => Promise<T>,
    success: string | ((result: T) => string | null),
  ): Promise<T | null>;
  attempt(key: string, action: () => Promise<unknown>, success: string | null): Promise<boolean>;
  ok(key: string, text: string): void;
  fail(key: string, error: unknown, notFound?: string): void;
  failWith(key: string, text: string): void;
  clear(): void;
}

export function useActionFeedback(): ActionFeedbackApi {
  const { t } = useI18n();
  const state = reactive<FeedbackState>({ key: null, kind: null, text: "" });
  const set = (key: string | null, kind: FeedbackState["kind"], text: string) => {
    state.key = key;
    state.kind = kind;
    state.text = text;
  };
  return {
    state,
    async run(key, action, success) {
      set(key, null, "");
      try {
        const result = await action();
        const text = typeof success === "function" ? success(result) : success;
        if (text) set(key, "ok", text);
        return result;
      } catch (e) {
        set(key, "error", errorMessage(e, t("common.error"), t("app.forbidden")));
        return null;
      }
    },
    async attempt(key, action, success) {
      set(key, null, "");
      try {
        await action();
        if (success) set(key, "ok", success);
        return true;
      } catch (e) {
        set(key, "error", errorMessage(e, t("common.error"), t("app.forbidden")));
        return false;
      }
    },
    ok: (key, text) => set(key, "ok", text),
    fail: (key, error, notFound) =>
      set(key, "error", errorMessage(error, t("common.error"), t("app.forbidden"), notFound)),
    failWith: (key, text) => set(key, "error", text),
    clear: () => set(null, null, ""),
  };
}
