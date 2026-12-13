<script setup lang="ts">
import { computed, onBeforeUnmount, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import type { Greeting, IdentityCandidate } from "@/kiosk/types";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import EmailField from "@/kiosk/components/EmailField.vue";
import IdentityChoice from "@/kiosk/components/IdentityChoice.vue";
import QrScanner from "@/kiosk/components/QrScanner.vue";
import { isRateLimited, retryDelayMs, scanFailure, singleRetry, WAIT_MS } from "@/kiosk/lib/scan_errors";
// Départ (KIO-07 ; V2-3, Axionyx 02/12) : QR de sortie (récapitulatif, e-mail, étiquette) ou adresse e-mail exacte validée
// par un bouton ; plus aucune recherche par nom (KIO-09). Par e-mail, la tablette ne montre que « Marie C. » (décision
// d'Axionyx de 22h00 ; « Qui êtes-vous ? » si l'adresse est partagée) avec « Confirmer mon départ » et « Ce n'est pas
// moi » ; la salutation (« Au revoir Madame Curie », V2-4) vient à l'au revoir. Le QR de sortie, personnel, part sans
// confirmation.
// L'au revoir reste jusqu'à « Terminer » ou au retour après 5 min sans geste (V2-5).
const { t, locale } = useI18n();
const store = useKioskStore();
const message = ref<string | null>(null);
const done = ref(false);
const greeting = ref<Greeting | null>(null);
// V2-13 : badge numéroté remis par l'accueil (mode « numéro » de l'entité), à rendre en partant.
const badgeNumber = ref<string | null>(null);
// Personnes retrouvées par l'e-mail (étiquettes seules) : départ seulement après « Confirmer mon départ ».
const candidates = ref<IdentityCandidate[] | null>(null);
const busy = ref(false);
const goodbye = computed(() => greeting.value?.[store.locale]?.goodbye ?? null);
// QR gardé après un 429 et réessayé seul une fois (scan_errors.ts).
const retry = singleRetry();
// Écran quitté PENDANT une requête (revue de code 11:23, Axionyx 12h24) : sa réponse n'a plus aucun effet (ni relance, ni
// message, ni avance) ; vérifié après chaque await.
let gone = false;
async function leave(token: string, retried = false) {
  if (busy.value || done.value) return;
  retry.cancel();
  busy.value = true;
  message.value = null;
  try {
    const result = await api<{ left: boolean; greeting?: Greeting; badge_number?: string | null }>(
      "/kiosk/departures",
      {
        method: "POST",
        body: JSON.stringify({ tenant: store.tenant?.public_id, token, locale: store.locale }),
      },
    );
    if (gone) return;
    greeting.value = result.greeting ?? null;
    badgeNumber.value = result.badge_number ?? null;
    // V2-5 : l'au revoir reste jusqu'à « Terminer » ou au retour après 5 min sans geste (5 s avant).
    done.value = true;
    store.touch();
  } catch (e) {
    if (gone) return;
    const text = scanFailure(e, t, "kiosk.qr_unknown");
    message.value = text;
    if (isRateLimited(e) && !retried) {
      store.touch();
      retry.schedule(() => void leave(token, true), retryDelayMs(e));
    } else if (isRateLimited(e))
      messageTimer = setTimeout(() => message.value === text && (message.value = null), WAIT_MS);
  } finally {
    busy.value = false;
  }
}
async function byEmail(email: string) {
  if (busy.value) return;
  busy.value = true;
  message.value = null;
  try {
    const found = await api<{ candidates: IdentityCandidate[] }>("/kiosk/departures/by_email", {
      method: "POST",
      body: JSON.stringify({ tenant: store.tenant?.public_id, email, locale: store.locale }),
    });
    if (gone) return;
    candidates.value = found.candidates;
    store.touch();
  } catch (e) {
    if (gone) return;
    message.value = scanFailure(e, t, "kiosk.email.unknown_departure");
  } finally {
    busy.value = false;
  }
}
// « Confirmer mon départ » (ou le nom touché) : confirmation, puis départ par le jeton de sortie rendu.
async function choose(ref: string) {
  if (busy.value) return;
  busy.value = true;
  try {
    const confirmed = await store.confirmIdentity(ref);
    if (gone) return;
    busy.value = false;
    if (confirmed) await leave(confirmed.token);
  } catch (e) {
    if (gone) return;
    candidates.value = null;
    message.value = scanFailure(e, t, "kiosk.email.unknown_departure");
  } finally {
    busy.value = false;
  }
}
function finish() {
  store.reset();
  locale.value = store.locale;
}
// Annulé au démontage (11/12, Axionyx 12h11) : aucun effet après avoir quitté l'écran.
let messageTimer: ReturnType<typeof setTimeout> | undefined;
onBeforeUnmount(() => {
  gone = true;
  retry.cancel();
  clearTimeout(messageTimer);
});
</script>
<template>
  <KioskFrame
    :title="
      t(done ? 'kiosk.goodbye_title' : candidates ? 'kiosk.departure_confirm_title' : 'kiosk.departure_title')
    "
    :back="!done"
    @back="store.home()"
  >
    <template v-if="done">
      <p class="kiosk-lead" data-testid="goodbye">
        <template v-if="goodbye">{{ goodbye }}. </template>{{ t("kiosk.goodbye") }}
      </p>
      <p v-if="badgeNumber" class="kiosk-instructions" role="status" data-testid="badge-return">
        {{ t("kiosk.badge_return", { number: badgeNumber }) }}
      </p>
      <button
        type="button"
        class="kiosk-choice kiosk-choice--primary"
        data-testid="goodbye-finish"
        @click="finish"
      >
        {{ t("kiosk.finish") }}
      </button>
    </template>
    <div v-else-if="candidates" data-testid="departure-confirm">
      <p v-if="message" class="kiosk-error" role="alert">{{ message }}</p>
      <IdentityChoice
        :candidates="candidates"
        :busy="busy"
        confirm-label="kiosk.departure_confirm"
        @choose="choose"
        @not-me="store.home()"
      />
    </div>
    <template v-else>
      <QrScanner hint="kiosk.qr_hint_departure" @decoded="leave" />
      <EmailField id="departure-email" label="kiosk.email.or" :busy="busy" @submit="byEmail" />
      <p v-if="message" class="kiosk-error" role="alert" data-testid="departure-message">{{ message }}</p>
    </template>
  </KioskFrame>
</template>
