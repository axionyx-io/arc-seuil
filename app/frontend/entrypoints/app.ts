// Back-office /app (ADR-0009) : application Vue montée sur le contexte de session servi par Rails.
import "@fontsource/roboto-condensed/400.css";
import "@fontsource/roboto-condensed/500.css";
import "@fontsource/roboto-condensed/700.css";
import { createApp } from "vue";
import { createPinia } from "pinia";
import App from "@/app/App.vue";
import { readContext } from "@/lib/context";
import { createAppI18n } from "@/lib/i18n";
import { setLostResponseMessage, setThrottledMessage } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
import { createAppRouter } from "@/app/router";
import { bindSignOut, setupEmergencyOffline } from "@/lib/emergency_offline";
import { watchTableLabels } from "@/lib/table_labels";
import type { AppContext } from "@/app/types";
import { setSessionSamples } from "@/lib/rich_text/schema";

const context = readContext<AppContext>("app");
const pinia = createPinia();
const i18n = createAppI18n(context.locale);
setLostResponseMessage((i18n.global as unknown as { t: (key: string) => string }).t("common.response_lost"));
// Refus par débit (429, lot RELIQUAT R1) : délai donné par le serveur, jamais inventé.
setThrottledMessage((minutes) => {
  const { t } = i18n.global as unknown as { t: (key: string, values?: Record<string, unknown>) => string };
  return minutes === undefined ? t("common.throttled") : t("common.throttled_minutes", { minutes });
});
const router = createAppRouter();
const app = createApp(App).use(pinia).use(i18n).use(router);
useSessionStore(pinia).boot(context);
setSessionSamples({ "tenant.name": context.tenant.name, "site.name": context.default_site_name });
app.mount("#app");
// Tableaux au téléphone : chaque cellule porte le titre de sa colonne (refonte visuelle du 27/11).
watchTableLabels(document.querySelector<HTMLElement>("#app") ?? document.body);
// Message du serveur (« Bienvenue, … ») : l'application ne recharge jamais la page ; il s'efface au premier changement
// d'écran ou après 10 s (audit neutre du 26/11 : resté 8 minutes et 10 écrans).
// Posé dans la page, en tête du contenu : en notification flottante, il
// couvrait le haut de la carte « Premiers pas ».
const flashes = document.querySelectorAll("body > .flash");
const main = document.querySelector("#main");
flashes.forEach((el) => {
  el.classList.add("server-flash");
  main?.prepend(el);
});
if (flashes.length > 0) {
  const dismiss = () => flashes.forEach((el) => el.remove());
  const timer = setTimeout(dismiss, 10_000);
  const stop = router.afterEach((_to, from) => {
    if (from.matched.length === 0) return; // navigation initiale
    clearTimeout(timer);
    dismiss();
    stop();
  });
}
// Liste d'urgence hors ligne pour les rôles autorisés (URG-05, DISP-03) ; jamais en aperçu ni sans le rôle.
void setupEmergencyOffline(context.permissions).catch(() => undefined);
bindSignOut(document.querySelector<HTMLFormElement>("#sign-out"));
