<script setup lang="ts">
import { onBeforeUnmount, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import type { IdentityCandidate } from "@/kiosk/types";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import EmailField from "@/kiosk/components/EmailField.vue";
import IdentityChoice from "@/kiosk/components/IdentityChoice.vue";
import QrScanner from "@/kiosk/components/QrScanner.vue";
import { isRateLimited, retryDelayMs, scanFailure, singleRetry, WAIT_MS } from "@/kiosk/lib/scan_errors";
// « J'ai un rendez-vous » (KIO-03 ; V2-3, Axionyx 02/12) : QR de l'invitation OU adresse e-mail exacte validée par un bouton,
// plus aucune recherche par nom. La réponse ne donne que « Marie C. » (décision d'Axionyx de 22h00) : « C'est bien moi »
// (ou le nom touché dans « Qui êtes-vous ? » pour une adresse partagée) confirme, et SEULEMENT ALORS viennent la
// salutation (V2-4), l'hôte et le jeton d'arrivée ; « Ce n'est pas moi » (Q4) revient à l'accueil sans rien écrire.
// Visiteur attendu sans adresse (Q6) : QR ou accueil, dit à l'écran. TÉLÉPHONE (KIO-14 ; décision d'Axionyx de 00h05) :
// ni caméra ni champ e-mail (recherche fermée au téléphone) ; l'écran explique le lien ou le QR de l'invitation et offre
// « Je n'ai pas mon invitation », qui mène au parcours d'un nouveau visiteur.
const { t } = useI18n();
const store = useKioskStore();
const message = ref<string | null>(null);
const busy = ref(false);
const candidates = ref<IdentityCandidate[] | null>(null);
// QR gardé après un 429 et réessayé seul une fois (scan_errors.ts).
const retry = singleRetry();
// Écran quitté PENDANT une requête (revue de code 11:23, Axionyx 12h24) : sa réponse n'a plus aucun effet (ni relance, ni
// message, ni avance) ; vérifié après chaque await.
let gone = false;
// Annulé au démontage (11/12, Axionyx 12h11) : aucun effet après avoir quitté l'écran.
let messageTimer: ReturnType<typeof setTimeout> | undefined;
onBeforeUnmount(() => {
  gone = true;
  retry.cancel();
  clearTimeout(messageTimer);
});
async function lookup(path: string, body: Record<string, string>, unknownKey: string, retried = false) {
  if (busy.value) return;
  retry.cancel();
  busy.value = true;
  message.value = null;
  try {
    const result = await api<{ candidates: IdentityCandidate[] }>(path, {
      method: "POST",
      body: JSON.stringify({ tenant: store.tenant?.public_id, locale: store.locale, ...body }),
    });
    if (gone) return;
    candidates.value = result.candidates;
    store.touch();
  } catch (e) {
    if (gone) return;
    const text = scanFailure(e, t, unknownKey);
    message.value = text;
    if (isRateLimited(e) && !retried && path.endsWith("lookup")) {
      store.touch();
      retry.schedule(() => void lookup(path, body, unknownKey, true), retryDelayMs(e));
    } else if (isRateLimited(e))
      messageTimer = setTimeout(() => message.value === text && (message.value = null), WAIT_MS);
  } finally {
    busy.value = false;
  }
}
const byQr = (token: string) => lookup("/kiosk/arrivals/lookup", { token }, "kiosk.qr_unknown");
const byEmail = (email: string) =>
  lookup("/kiosk/arrivals/by_email", { email }, "kiosk.email.unknown_appointment");
async function choose(ref: string) {
  if (busy.value) return;
  busy.value = true;
  message.value = null;
  try {
    const confirmed = await store.confirmIdentity(ref);
    if (gone) return;
    if (!confirmed || !confirmed.host || !confirmed.visitor_type) return;
    await store.startAnnounced(confirmed.token, {
      greeting: confirmed.greeting,
      host: confirmed.host,
      visitor_type: confirmed.visitor_type,
      facts: confirmed.facts ?? null,
      type: confirmed.type,
    });
  } catch (e) {
    if (gone) return;
    candidates.value = null;
    message.value = scanFailure(e, t, "kiosk.qr_unknown");
  } finally {
    busy.value = false;
  }
}
function withoutInvitation() {
  store.home();
  store.chooseAction("unannounced");
}
// « Ce n'est pas moi » : rien n'est enregistré, l'accueil revient (Q4).
function notMe() {
  candidates.value = null;
  store.home();
}
</script>
<template>
  <KioskFrame
    :title="
      candidates
        ? t(candidates.length > 1 ? 'kiosk.email.who_title' : 'kiosk.email.confirm_title')
        : t('kiosk.expected_title')
    "
    back
    @back="store.back()"
  >
    <IdentityChoice
      v-if="candidates"
      :candidates="candidates"
      :busy="busy"
      @choose="choose"
      @not-me="notMe"
    />
    <div v-else-if="store.remote" class="kiosk-results" data-testid="remote-appointment">
      <p class="kiosk-lead">{{ t("kiosk.email.remote_hint") }}</p>
      <button type="button" class="kiosk-choice" @click="withoutInvitation">
        {{ t("kiosk.email.remote_without_invitation") }}
      </button>
    </div>
    <template v-else>
      <QrScanner @decoded="byQr" />
      <EmailField id="appointment-email" label="kiosk.email.or" :busy="busy" @submit="byEmail" />
      <p v-if="message" class="kiosk-error" role="alert" data-testid="qr-message">{{ message }}</p>
      <p class="kiosk-hint" data-testid="no-email-hint">{{ t("kiosk.email.no_email") }}</p>
    </template>
  </KioskFrame>
</template>
