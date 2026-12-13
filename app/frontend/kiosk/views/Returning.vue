<script setup lang="ts">
import { ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, ApiError } from "@/lib/api";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import type { IdentityCandidate, IdentityConfirmed } from "@/kiosk/types";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import EmailField from "@/kiosk/components/EmailField.vue";
import IdentityChoice from "@/kiosk/components/IdentityChoice.vue";
import ReturningCardForm from "@/kiosk/components/ReturningCardForm.vue";
import { scanFailure } from "@/kiosk/lib/scan_errors";
// « Je suis déjà venu·e » (V2-2, Axionyx 02/12 : « j'entre mon adresse e-mail … se retrouve avec déjà les informations …
// on continue la suite ») : e-mail exact validé par un bouton. La réponse ne donne que « Marie C. » (décision d'Axionyx
// de 22h00) ; « C'est bien moi » (ou le nom touché dans « Qui êtes-vous ? ») confirme, puis : rendez-vous du jour = même
// suite que le QR ; sinon (Q2) la fiche est reprise par le serveur (jeton scellé), le visiteur choisit son motif et son
// hôte, puis la suite du parcours sans retaper son identité. « Ce n'est pas moi » (Q4) revient à l'accueil sans rien
// écrire. Adresse inconnue : message neutre et parcours d'un nouveau visiteur. Jamais sur le téléphone (KIO-14).
const { t, locale } = useI18n();
const store = useKioskStore();
const message = ref<string | null>(null);
const unknown = ref(false);
const busy = ref(false);
const candidates = ref<IdentityCandidate[] | null>(null);
// Point 2 de la fiche V2 : fiche du contact confirmé (personne déjà venue sans rendez-vous), à la place de « C'est bien
// vous ? ». Vidée par « Ce n'est pas moi », le retour et l'inactivité (le composant disparaît avec l'écran).
const card = ref<IdentityConfirmed | null>(null);
async function identify(email: string) {
  if (busy.value) return;
  busy.value = true;
  message.value = null;
  unknown.value = false;
  try {
    candidates.value = (
      await api<{ candidates: IdentityCandidate[] }>("/kiosk/returning", {
        method: "POST",
        body: JSON.stringify({ tenant: store.tenant?.public_id, email, locale: store.locale }),
      })
    ).candidates;
    store.touch();
    const only = candidates.value?.length === 1 ? candidates.value[0] : null;
    if (only?.kind === "returning") {
      busy.value = false;
      await choose(only.ref);
    }
  } catch (e) {
    const expectedOnly = e instanceof ApiError && e.status === 403;
    unknown.value = e instanceof ApiError && e.status === 404;
    message.value = expectedOnly
      ? t("kiosk.expected_only")
      : scanFailure(e, t, "kiosk.email.unknown_returning");
  } finally {
    busy.value = false;
  }
}
async function choose(ref: string) {
  if (busy.value) return;
  busy.value = true;
  try {
    const confirmed = await store.confirmIdentity(ref);
    if (!confirmed) return;
    if (confirmed.kind === "appointment" && confirmed.host && confirmed.visitor_type) {
      await store.startAnnounced(confirmed.token, {
        greeting: confirmed.greeting,
        host: confirmed.host,
        visitor_type: confirmed.visitor_type,
        facts: confirmed.facts ?? null,
        type: confirmed.type,
      });
      return;
    }
    if (confirmed.card) {
      card.value = confirmed;
      return;
    }
    startReturning(confirmed, {});
  } catch (e) {
    candidates.value = null;
    message.value = scanFailure(e, t, "kiosk.email.unknown_returning");
  } finally {
    busy.value = false;
  }
}
function startReturning(identity: IdentityConfirmed, values: Record<string, string>) {
  store.startReturning(
    identity.token,
    identity.greeting,
    identity.locale ?? null,
    identity.facts ?? null,
    identity.card ?? null,
    values,
  );
  locale.value = store.locale;
}
function notMe() {
  candidates.value = null;
  card.value = null;
  store.home();
}
function asNewVisitor() {
  store.home();
  store.chooseAction("unannounced");
}
</script>
<template>
  <KioskFrame
    :title="
      card?.card
        ? t('kiosk.returning_card.title')
        : candidates
          ? t(candidates.length > 1 ? 'kiosk.email.who_title' : 'kiosk.email.confirm_title')
          : t('kiosk.returning_title')
    "
    back
    @back="store.home()"
  >
    <ReturningCardForm
      v-if="card?.card"
      :card="card.card"
      :busy="busy"
      @confirm="(values) => card && startReturning(card, values)"
      @not-me="notMe"
    />
    <IdentityChoice
      v-else-if="candidates"
      :candidates="candidates"
      :busy="busy"
      @choose="choose"
      @not-me="notMe"
    />
    <template v-else>
      <p class="kiosk-hint">{{ t("kiosk.email.returning_hint") }}</p>
      <EmailField id="returning-email" :busy="busy" @submit="identify" />
      <p v-if="message" class="kiosk-error" role="alert" data-testid="returning-message">{{ message }}</p>
      <button
        v-if="unknown && !store.tenant?.expected_only"
        type="button"
        class="kiosk-choice"
        data-testid="returning-as-new"
        @click="asNewVisitor"
      >
        {{ t("kiosk.email.as_new") }}
      </button>
    </template>
  </KioskFrame>
</template>
