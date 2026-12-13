<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, watch } from "vue";
import { useI18n } from "vue-i18n";
import { heartbeatPayload, useKioskStore } from "@/kiosk/stores/kiosk";
import { SCREENS } from "@/kiosk/screens";
import { translateDemoBanner } from "@/lib/demo_banner";
import Welcome from "@/kiosk/views/Welcome.vue";
import Offline from "@/kiosk/views/Offline.vue";
// Coquille du kiosque : écran courant (store.screen), battement vers le serveur (statut ADM-11), retour
// automatique à l'accueil (KIO-08) et consigne « Adressez-vous à l'accueil » réseau coupé (KIO-15).
const HEARTBEAT_ONLINE_MS = 30_000;
const HEARTBEAT_OFFLINE_MS = 5_000;
const { t, locale } = useI18n();
const store = useKioskStore();
const current = computed(() => (store.online ? (SCREENS[store.screen] ?? Welcome) : Offline));
const timers: ReturnType<typeof setInterval>[] = [];
let beat: ReturnType<typeof setTimeout> | undefined;
function setOnline(online: boolean) {
  if (store.online === online) return;
  // Coupure ou retour du réseau : rien de la saisie en cours n'est conservé.
  store.reset();
  locale.value = store.locale;
  store.online = online;
}
async function heartbeat() {
  try {
    const token = document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? "";
    // Point 18 de la V2 : corps du battement dans heartbeatPayload (stores/kiosk.ts) ; aucune donnée du visiteur.
    const response = await fetch("/kiosk/heartbeat", {
      method: "POST",
      credentials: "same-origin",
      headers: { "X-CSRF-Token": token, Accept: "application/json", "Content-Type": "application/json" },
      body: JSON.stringify(heartbeatPayload(store)),
    });
    if (response.status === 401) window.location.assign("/kiosk/activate");
    setOnline(response.ok);
    if (response.ok) {
      const body = (await response.json().catch(() => null)) as { config_version?: string } | null;
      store.configChanged(body?.config_version);
    }
  } catch {
    setOnline(false);
  }
  beat = setTimeout(heartbeat, store.online ? HEARTBEAT_ONLINE_MS : HEARTBEAT_OFFLINE_MS);
}
// V2-5 : tout geste sur la page compte (toucher, défilement, clavier), même sans action du parcours ; le minuteur
// unique de 5 min repart du dernier.
const GESTURES = ["pointerdown", "touchstart", "wheel", "keydown", "scroll", "input"] as const;
const gesture = () => store.touch();
function resetIfIdle() {
  // Tablette simulée du Studio (contrôle de code m7) : c'est l'éditeur qui choisit l'écran montré ; jamais de retour
  // automatique à l'accueil au bout de 60 s.
  if (store.context?.preview?.design) return;
  if (store.inactive()) {
    store.reset();
    locale.value = store.locale;
  }
  // Point 18 : une version en attente s'applique dès que la tablette est au repos.
  store.applyIfAtRest();
}
const goOffline = () => setOnline(false);
// Langue de la page = langue choisie (audit neutre du 26/11 : restait « fr » en DE/EN ; lecteurs d'écran, césure).
// Le bandeau de démonstration suit aussi (relecture du PDF du 28/11, lot C : il restait en français).
watch(
  locale,
  (value) => {
    document.documentElement.lang = value;
    translateDemoBanner(value);
  },
  { immediate: true },
);
// Téléphone du visiteur (KIO-14) : le jeton du QR quitte la barre d'adresse et l'historique (audit neutre du 26/11) ;
// les appels le portent dans l'en-tête X-Seuil-Remote, un rechargement le relit dans un cookie HttpOnly du serveur.
if (store.remote && window.location.search.includes("token="))
  window.history.replaceState(null, "", window.location.pathname);
const goOnline = () => {
  if (store.preview || store.remote) return setOnline(true);
  clearTimeout(beat);
  void heartbeat();
};
onMounted(() => {
  timers.push(setInterval(resetIfIdle, 1_000));
  GESTURES.forEach((type) => document.addEventListener(type, gesture, { capture: true, passive: true }));
  window.addEventListener("offline", goOffline);
  window.addEventListener("online", goOnline);
  // Un aperçu n'est pas une tablette : pas de battement (ADM-08).
  if (!store.preview && !store.remote) void heartbeat(); // ni aperçu ni téléphone (KIO-14) : pas une tablette
});
// Jumeau du Studio (mode design) : classe sur <body> pour l'aspect « tablette réelle » des choix inactifs (ui.css).
watch(
  () => !!store.context?.preview?.design,
  (design) => document.body.classList.toggle("kiosk--design", design),
  { immediate: true },
);
onBeforeUnmount(() => {
  timers.forEach(clearInterval);
  GESTURES.forEach((type) => document.removeEventListener(type, gesture, { capture: true }));
  clearTimeout(beat);
  window.removeEventListener("offline", goOffline);
  window.removeEventListener("online", goOnline);
});
</script>
<template>
  <!-- Bandeau d'aperçu (ADM-08) : pas dans le jumeau du Studio (mode design), dont le cadre dit déjà « simulée » ; sinon il
       décale l'écran de 46 px et le jumeau n'est plus la tablette (V2-17 F, tablette = jumeau au pixel). -->
  <p
    v-if="store.preview && !store.context?.preview?.design"
    class="kiosk-preview-banner"
    role="status"
    data-testid="preview-banner"
  >
    {{ t("kiosk.preview_banner") }}
  </p>
  <component :is="current" />
</template>
