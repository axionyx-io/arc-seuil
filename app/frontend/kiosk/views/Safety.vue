<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import { isRateLimited, WAIT_MS } from "@/kiosk/lib/scan_errors";
// Consignes de sécurité du type (KIO-12) : texte, ou vidéo courte à regarder jusqu'au bout, à chaque visite ou à la
// première seulement (le serveur le dit et l'exige) ; écran sauté si elles ne sont pas dues. La vidéo ne démarre
// jamais seule ; tant qu'elle joue, l'inactivité de 60 s (KIO-08) ne remet pas la tablette à l'accueil.
const { t } = useI18n();
const store = useKioskStore();
const loading = ref(true);
const failed = ref(false);
// Limite de débit de la tablette : « Patientez quelques secondes », nouvel essai seul après WAIT_MS (jamais « Adressez-vous
// à l'accueil » pour un 429).
const waiting = ref(false);
const watched = ref(false);
const canContinue = computed(() => !store.safety?.video || watched.value);
// Annulé au démontage (11/12, Axionyx 12h11) : aucun effet après avoir quitté l'écran.
let retryTimer: ReturnType<typeof setTimeout> | undefined;
// Écran quitté PENDANT la requête (revue de code 11:23) : sa réponse, succès ou 429, n'a plus aucun effet (ni relance ni avance).
let gone = false;
async function load() {
  waiting.value = false;
  try {
    const safety = await store.loadSafety();
    if (gone) return;
    loading.value = false;
    if (!safety) await store.advance();
  } catch (e) {
    if (gone) return;
    loading.value = false;
    if (isRateLimited(e)) {
      waiting.value = true;
      retryTimer = setTimeout(() => void load(), WAIT_MS);
    } else failed.value = true;
  }
}
onMounted(load);
onBeforeUnmount(() => {
  gone = true;
  clearTimeout(retryTimer);
});
async function confirm() {
  store.safetyViewed = true;
  await store.advance();
}
</script>
<template>
  <KioskFrame :title="t('kiosk.safety_title')" back @back="store.back()">
    <p v-if="loading" class="kiosk-hint">{{ t("common.loading") }}</p>
    <p v-else-if="waiting" class="kiosk-hint" role="status">{{ t("kiosk.wait_seconds") }}</p>
    <p v-else-if="failed" class="kiosk-error" role="alert">{{ t("kiosk.degraded") }}</p>
    <template v-else-if="store.safety">
      <!-- Consignes : HTML de RichText::HtmlRenderer (serveur, assaini), jamais un texte saisi ; sinon texte brut. -->
      <!-- eslint-disable vue/no-v-html -->
      <div
        v-if="store.safety.html"
        class="kiosk-instructions kiosk-rich"
        data-testid="safety-text"
        v-html="store.safety.html"
      />
      <!-- eslint-enable vue/no-v-html -->
      <p v-else-if="store.safety.text" class="kiosk-instructions" data-testid="safety-text">
        {{ store.safety.text }}
      </p>
      <video
        v-if="store.safety.video"
        class="kiosk-video"
        data-testid="safety-video"
        :src="store.safety.video"
        controls
        playsinline
        preload="metadata"
        @timeupdate="store.touch()"
        @ended="watched = true"
      ></video>
      <p v-if="store.safety.video && !watched" class="kiosk-hint">{{ t("kiosk.safety_watch") }}</p>
      <p v-if="store.errors.safety" class="kiosk-error" role="alert">{{ store.errors.safety }}</p>
      <button
        type="button"
        class="kiosk-choice kiosk-choice--primary"
        data-testid="safety-confirm"
        :disabled="!canContinue || store.submitting"
        @click="confirm"
      >
        {{ t("kiosk.safety_confirm") }}
      </button>
    </template>
  </KioskFrame>
</template>
