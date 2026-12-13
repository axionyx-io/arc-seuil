<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { languageName } from "@/lib/i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import { isRateLimited, WAIT_MS } from "@/kiosk/lib/scan_errors";
import SignaturePad from "@/kiosk/components/SignaturePad.vue";
// Règlement à lire jusqu'en bas puis à signer au doigt (KIO-05) ; écran sauté si les signatures du visiteur
// sont encore valables. Le texte est le HTML assaini par le serveur (SafeMarkdown, plan §4.5).
const { t } = useI18n();
const store = useKioskStore();
const loading = ref(true);
const failed = ref(false);
// Limite de débit de la tablette : « Patientez quelques secondes », nouvel essai seul après WAIT_MS (jamais « Adressez-vous
// à l'accueil » pour un 429).
const waiting = ref(false);
const readToEnd = ref(false);
const sentinel = ref<HTMLElement | null>(null);
let observer: IntersectionObserver | null = null;
// Annulé au démontage (11/12, Axionyx 12h11) : aucun effet après avoir quitté l'écran.
let retryTimer: ReturnType<typeof setTimeout> | undefined;
// Écran quitté PENDANT la requête (revue de code 11:23) : sa réponse, succès ou 429, n'a plus aucun effet (ni relance ni avance).
let gone = false;
let frame = 0;
async function load() {
  waiting.value = false;
  try {
    const policies = await store.loadPolicies();
    if (gone) return;
    if (policies.length === 0) {
      // Rien à signer : l'écran passe sans jamais montrer son titre (titre neutre gardé jusqu'à l'écran suivant).
      await store.advance();
      loading.value = false; // encore sur cet écran (refus du serveur) : il s'affiche normalement
      return;
    }
    loading.value = false;
    // Le bouton de signature ne s'active qu'une fois le texte lu jusqu'en bas.
    frame = requestAnimationFrame(() => {
      if (!sentinel.value) return;
      observer = new IntersectionObserver((entries) => {
        if (entries.some((e) => e.isIntersecting)) readToEnd.value = true;
      });
      observer.observe(sentinel.value);
    });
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
  observer?.disconnect();
  cancelAnimationFrame(frame);
  clearTimeout(retryTimer);
});
</script>
<template>
  <!-- Titre neutre tant que les règlements à signer ne sont pas connus : rien ne s'affiche pour qui est dispensé
       (audit neutre du 26/11 : titre « Règlement à lire et signer » qui clignotait). -->
  <KioskFrame :title="loading ? t('common.loading') : t('kiosk.policy_title')" back @back="store.back()">
    <p v-if="loading" class="kiosk-hint">{{ t("common.loading") }}</p>
    <p v-else-if="waiting" class="kiosk-hint" role="status">{{ t("kiosk.wait_seconds") }}</p>
    <p v-else-if="failed" class="kiosk-error" role="alert">{{ t("kiosk.degraded") }}</p>
    <template v-else-if="store.policies?.length">
      <!-- Région défilante (WCAG 2.1 AA, audit du 17/11) : focalisable, rôle et nom, comme ScrollRegion du back-office. -->
      <div
        class="policy-scroll"
        data-testid="policy-text"
        tabindex="0"
        role="region"
        :aria-label="t('kiosk.policy_title')"
        @scroll="store.touch()"
      >
        <article v-for="policy in store.policies" :key="policy.id" class="policy">
          <h3>{{ policy.title }}</h3>
          <p v-if="policy.fallback" class="policy-fallback" data-testid="policy-fallback">
            {{ t("kiosk.policy_fallback", { language: languageName(policy.locale ?? "") }) }}
          </p>
          <!-- eslint-disable-next-line vue/no-v-html -->
          <div :lang="policy.locale" v-html="policy.html" />
        </article>
        <div ref="sentinel" class="policy-end" data-testid="policy-end"></div>
      </div>
      <!-- Place gardée une fois le texte lu : le bouton ne saute plus (audit neutre du 26/11, 46 px). -->
      <p class="kiosk-hint" :class="{ 'is-hidden': readToEnd }" :aria-hidden="readToEnd">
        {{ t("kiosk.policy_scroll") }}
      </p>
      <SignaturePad @change="store.sign" />
      <p v-if="store.errors.signature || store.errors.policy" class="kiosk-error" role="alert">
        {{ store.errors.signature ?? store.errors.policy }}
      </p>
      <button
        type="button"
        class="kiosk-choice kiosk-choice--primary"
        data-testid="sign"
        :disabled="!readToEnd || !store.signature || store.submitting"
        @click="store.advance()"
      >
        {{ t("kiosk.sign_accept") }}
      </button>
    </template>
  </KioskFrame>
</template>
