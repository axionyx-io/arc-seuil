// Kiosque /kiosk (ADR-0009) : application Vue cloisonnée, montée sur le contexte servi par Rails.
// Police du langage visuel de bobine (ADR-0027), auto-hébergée (CSP font-src 'self').
import "@fontsource/roboto-condensed/400.css";
import "@fontsource/roboto-condensed/700.css";
import { createApp } from "vue";
import { createPinia } from "pinia";
import App from "@/kiosk/App.vue";
import { readContext } from "@/lib/context";
import { createAppI18n } from "@/lib/i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { SCREENS } from "@/kiosk/screens";
import { defaultHeaders, setLostResponseMessage, setUnauthorizedHandler } from "@/lib/api";
import { dismissKioskFlashes } from "@/lib/kiosk_flash";
import type { KioskContext } from "@/kiosk/types";

const context = readContext<KioskContext>("kiosk");
if (context.preview?.token) defaultHeaders["X-Seuil-Preview"] = context.preview.token;
// Téléphone du visiteur (KIO-14) : chaque appel /kiosk/* porte le jeton de la session sans contact.
if (context.remote?.token) defaultHeaders["X-Seuil-Remote"] = context.remote.token;
const pinia = createPinia();
const kioskI18n = createAppI18n(context.locale);
setLostResponseMessage(
  (kioskI18n.global as unknown as { t: (key: string) => string }).t("common.response_lost"),
);
// Borne révoquée pendant le parcours : tout appel refusé en 401 rouvre l'écran d'activation, qui dit
// au visiteur de s'adresser à l'accueil (comme le battement, App.vue). Ni aperçu ni téléphone : ce ne sont pas des tablettes.
if (!context.preview && !context.remote)
  setUnauthorizedHandler(() => window.location.assign("/kiosk/activate"));
const app = createApp(App).use(pinia).use(kioskI18n);
const store = useKioskStore(pinia);
store.registerScreens(Object.keys(SCREENS));
store.boot(context);
app.mount("#kiosk");

// Tablette simulée du Studio (V2-17/18) : pont postMessage chargé à la demande, jamais sur une vraie tablette.
if (context.preview?.design)
  void import("@/kiosk/design/bridge").then(({ startDesignBridge }) => startDesignBridge(store));

// Message du serveur (« Tablette activée ») : destiné à la personne qui installe la tablette ; la page ne se recharge
// jamais : retiré après le premier toucher ou à 8 s, jamais pendant un appui (lib/kiosk_flash.ts).
dismissKioskFlashes(Array.from(document.querySelectorAll("body > .flash")));

// Service worker (KIO-15) : repli hors ligne et ressources statiques en cache ; jamais en aperçu (ADM-08).
if ("serviceWorker" in navigator && !context.preview && !context.remote) {
  navigator.serviceWorker.register("/kiosk/service-worker.js", { scope: "/kiosk" }).catch(() => undefined);
  void navigator.serviceWorker.ready.then((registration) => {
    const urls = performance
      .getEntriesByType("resource")
      .map((entry) => entry.name)
      .filter((name) => /\/vite[^/]*\/assets\//.test(new URL(name).pathname));
    registration.active?.postMessage({ type: "cache-assets", urls });
  });
}
