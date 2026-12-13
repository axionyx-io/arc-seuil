// Pont du jumeau de tablette (V2-17/18, contrat du jumeau et de la publication §5), chargé à la demande sur /kiosk/design/:token
// seulement (chunk séparé : budget du bundle kiosque intact). Messages { source: "seuil-twin", v: 1, type, … } :
// parent → iframe : parts, screen, locale ; iframe → parent : ready, screen, error. Origine vérifiée des deux côtés :
// la page n'est encadrable que par la même origine (frame-ancestors 'self') et n'accepte que window.parent de même
// origine.
import { watch } from "vue";
import type { useKioskStore } from "@/kiosk/stores/kiosk";
import type { KioskTenant } from "@/kiosk/types";
import { applyDesignParts } from "@/kiosk/design/parts";
import "@/kiosk/design/appearance_part";
// Parts des lots, chargées avec le pont (chunk du jumeau seulement).
import "@/kiosk/design/journeys_part";
import "@/kiosk/design/texts_part";
import { watchTextContrast } from "@/kiosk/design/text_contrast";
import { arrangedZones, startArrange } from "@/kiosk/design/arrange";
import { check, measure } from "@/kiosk/design/guards";
import { flushPendingFits } from "@/kiosk/layout/fit_gate";

type Store = ReturnType<typeof useKioskStore>;
export type TwinMessage = { source: "seuil-twin"; v: 1; type: string; [key: string]: unknown };

const SOURCE = "seuil-twin";
// Repli de la mesure des garde-fous quand le cadre ne reçoit plus d'image (WebKit, tablette simulée hors de la vue).
export const GUARDS_FALLBACK_MS = 50;
// Copie profonde d'un état Pinia (proxy réactif : structuredClone le refuse).
const copy = <T>(value: T): T => JSON.parse(JSON.stringify(value)) as T;

export function isTwinMessage(data: unknown): data is TwinMessage {
  return (
    typeof data === "object" &&
    data !== null &&
    (data as TwinMessage).source === SOURCE &&
    (data as TwinMessage).v === 1 &&
    typeof (data as TwinMessage).type === "string"
  );
}

export function startDesignBridge(store: Store, win: Window = window): () => void {
  const parent = win.parent;
  const origin = win.location.origin;
  const post = (type: string, extra: Record<string, unknown> = {}) => {
    if (parent && parent !== win) parent.postMessage({ source: SOURCE, v: 1, type, ...extra }, origin);
  };
  // Entités servies d'origine : chaque brouillon repart d'elles (jamais d'un brouillon précédent).
  const served: KioskTenant[] = copy(store.context?.tenants ?? []);

  const onMessage = (event: MessageEvent) => {
    if (event.origin !== origin || event.source !== parent || !isTwinMessage(event.data)) return;
    const message = event.data;
    if (message.type === "parts" && store.context) {
      const parts = (message.parts ?? {}) as Record<string, unknown>;
      // Numéro du brouillon d'apparence reçu, renvoyé avec la mesure de son rendu (revue ar-M1 bis).
      const render = (parts.appearance as { render?: unknown } | undefined)?.render;
      renderNumber = typeof render === "number" ? render : 0;
      const unknown = new Set<string>();
      store.context.tenants = served.map((tenant) => {
        const result = applyDesignParts(copy(tenant), parts);
        result.unknown.forEach((key) => unknown.add(key));
        return result.tenant;
      });
      if (unknown.size) post("error", { reason: "unknown_parts", parts: [...unknown] });
      contrast?.remeasure(); // une part reçue = un onglet qui écoute : il reçoit la mesure, même inchangée
    } else if (
      message.type === "screen" &&
      typeof message.screen === "string" &&
      store.availableScreens.includes(message.screen)
    ) {
      store.screen = message.screen;
    } else if (message.type === "locale" && typeof message.locale === "string") {
      store.setLocale(message.locale);
    } else if (message.type === "arrange") {
      // Mise en page au doigt (point 17) : blocs saisissables, zones vides montrées comme cibles.
      win.document?.body?.classList.toggle("kiosk--arranging", message.on === true);
    }
    if (message.type === "parts" || message.type === "arrange") reportGuards();
  };
  // Garde-fous MESURÉS sur le rendu (guards.ts) après chaque brouillon reçu : le Studio annule un déplacement qui
  // ferait sortir de l'écran un bloc obligatoire ou rendrait une cible trop petite (point 17, P5).
  let guardsFrame = 0;
  let guardsTimer = 0;
  let renderNumber = 0;
  function reportGuards() {
    if (typeof win.requestAnimationFrame !== "function" || !win.document?.querySelector) return;
    win.cancelAnimationFrame(guardsFrame);
    win.clearTimeout(guardsTimer);
    // Deux images : rendu de Vue, puis resserrement de KioskFrame (data-density). Écart Chromium/WebKit de la démo
    // e33b6b0e (relecture2 08/12 15h16) : WebKit ne donne AUCUNE image à un cadre défilé hors de la vue (tablette
    // simulée au-dessus des boutons ↑ ↓) ; sans repli, aucun rapport, et le Studio annulait tout déplacement au bout
    // de 2 s. Repli : mesure au plus tard après GUARDS_FALLBACK_MS (la mise en page se lit sans image ; KioskFrame
    // resserrement en attente appliqué d'abord, fit_gate.ts). Une seule mesure par brouillon : la première des deux voies.
    const report = () => {
      win.cancelAnimationFrame(guardsFrame);
      win.clearTimeout(guardsTimer);
      flushPendingFits(); // jamais une mesure avant le resserrement programmé (kd-m1 : cause, pas durée)
      const measured = measure(win.document);
      // Avec la disposition MESURÉE : le Studio ne juge un déplacement que sur le rendu qui le montre (jamais sur le
      // rapport d'un rendu précédent encore en route).
      if (measured)
        post("guards", {
          problems: check(measured),
          zones: arrangedZones(win.document),
          render: renderNumber,
        });
    };
    guardsFrame = win.requestAnimationFrame(() => {
      guardsFrame = win.requestAnimationFrame(report);
    });
    guardsTimer = win.setTimeout(report, GUARDS_FALLBACK_MS);
  }
  const stopArrange = startArrange(win, post);
  win.addEventListener("message", onMessage);
  // Remesure sans nouveau brouillon (revue Axionyx kd-m4, kd-m5) : la tablette simulée tournée (cadre redimensionné)
  // et une police arrivée après coup (le resserrement de KioskFrame suit « loadingdone ») changent la mise en page ;
  // le Studio reçoit la mesure de ce que la tablette montre maintenant.
  win.addEventListener("resize", reportGuards);
  const fonts = win.document?.fonts;
  fonts?.addEventListener?.("loadingdone", reportGuards);
  // Échap dans la tablette simulée : le Studio sort du plein écran (le focus est dans le cadre, la page parente ne
  // reçoit pas la touche ; DECISIONS 05h34).
  const onKey = (event: KeyboardEvent) => {
    if (event.key === "Escape") post("escape");
  };
  win.addEventListener("keydown", onKey);
  const onFocus = () => post("focus");
  const onBlur = () => post("blur");
  win.addEventListener("focus", onFocus);
  win.addEventListener("blur", onBlur);
  // Firefox (regeste clavier G 07/12, M2) : le Tab qui entre dans la tablette ne donne pas toujours l'évènement « focus »
  // de la fenêtre ; un élément de la page qui prend le focus (focusin), ou une touche relâchée ici (keyup), le signalent.
  const doc = win.document;
  const onFocusIn = () => post("focus");
  const onKeyUp = (event: KeyboardEvent) => {
    if (event.key === "Tab" && doc?.hasFocus()) post("focus");
  };
  doc?.addEventListener("focusin", onFocusIn);
  doc?.addEventListener("keyup", onKeyUp);
  // Contraste du logo mesuré par la tablette (LogoImage) : relayé au Studio, qui avertit sous 3:1 (DECISIONS 04h17).
  const onLogo = (event: Event) => {
    const ratio = (event as CustomEvent<{ ratio: number | null }>).detail?.ratio;
    post("notice", { code: "logo_contrast", value: typeof ratio === "number" ? ratio : null });
  };
  win.addEventListener("seuil:logo-contrast", onLogo);
  // Contraste des textes riches mis en couleur, contre le fond de leur zone (V2 point 15, décision 04h56) : le Studio
  // avertit sous 4,5:1, jamais un refus.
  const contrast =
    win.document?.body && typeof MutationObserver === "function"
      ? watchTextContrast(
          (value) => post("notice", { code: "text_contrast", value: null, detail: value }),
          win,
        )
      : null;
  const stop = watch(
    () => store.screen,
    (screen) => post("screen", { screen }),
  );
  post("ready", { screen: store.screen });
  // Focus reçu avant que le pont n'écoute (Tab dans le cadre pendant son chargement) : l'anneau suit quand même.
  if (win.document?.hasFocus()) post("focus");
  return () => {
    win.removeEventListener("message", onMessage);
    win.removeEventListener("resize", reportGuards);
    fonts?.removeEventListener?.("loadingdone", reportGuards);
    win.removeEventListener("keydown", onKey);
    win.removeEventListener("focus", onFocus);
    win.removeEventListener("blur", onBlur);
    doc?.removeEventListener("focusin", onFocusIn);
    doc?.removeEventListener("keyup", onKeyUp);
    win.removeEventListener("seuil:logo-contrast", onLogo);
    contrast?.stop();
    stop();
    stopArrange();
    if (typeof win.cancelAnimationFrame === "function") win.cancelAnimationFrame(guardsFrame);
    if (typeof win.clearTimeout === "function") win.clearTimeout(guardsTimer);
  };
}
