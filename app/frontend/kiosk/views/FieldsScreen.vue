<script setup lang="ts">
import { computed } from "vue";
import { useI18n } from "vue-i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import FieldInput from "@/kiosk/components/FieldInput.vue";
import PrivacyNotice from "@/kiosk/components/PrivacyNotice.vue";
// Écran de saisie : identité (champs standard) ou formulaire (champs personnalisés) du type (ADM-05, KIO-04).
const props = defineProps<{ standard: boolean }>();
const { t } = useI18n();
const store = useKioskStore();
// « Déjà venu·e » d'un groupe (point 2) : l'identité vient de la fiche ; l'écran ne demande que le nombre de participants,
// jamais ce que la fiche connaît déjà. Rouvert par un refus du serveur (unlocked), il redevient l'écran d'identité entier.
const participantsOnly = computed(
  () =>
    props.standard &&
    store.action === "returning" &&
    store.visitorType?.group_visit === true &&
    !store.unlocked.includes("identity"),
);
const fields = computed(() =>
  participantsOnly.value
    ? []
    : (store.visitorType?.fields ?? []).filter((f) => f.standard === props.standard),
);
// Contrôle immédiat des champs obligatoires ; le serveur revalide tout (FormAnswers).
const group = computed(() => props.standard && store.visitorType?.group_visit === true);
// NOT-07 : le visiteur donne lui-même ses accords SMS au numéro qu'il saisit, PAR USAGE (décision 21h33) ; quand les
// proposer = règle du serveur (SmsConsentOffer) : accès Wi-Fi de cette visite, et rappels des visites suivantes.
const smsStep = computed(
  () => props.standard && store.action === "unannounced" && fields.value.some((f) => f.key === "phone"),
);
const smsOffered = computed(() => smsStep.value && store.visitorType?.sms_wifi_offered === true);
const remindersOffered = computed(() => smsStep.value && store.visitorType?.sms_reminders_offered === true);
const complete = computed(() => fieldsComplete.value && (!group.value || (store.participants ?? 0) >= 1));
const fieldsComplete = computed(() =>
  fields.value.every(
    (f) =>
      !f.required ||
      // Oui/non obligatoire : « Oui » OU « Non » répondu (audit neutre du 26/11 : « Non » était impossible).
      (f.kind === "boolean"
        ? typeof store.values[f.key] === "boolean"
        : `${store.values[f.key] ?? ""}`.trim() !== ""),
  ),
);
</script>
<template>
  <KioskFrame
    :title="
      t(participantsOnly ? 'kiosk.group_size_title' : standard ? 'kiosk.identity_title' : 'kiosk.form_title')
    "
    back
    @back="store.back()"
  >
    <form class="kiosk-form" @submit.prevent="store.advance()">
      <p v-if="standard && store.completeInfo" class="kiosk-hint" role="status" data-testid="complete-info">
        {{ t("kiosk.returning_card.complete") }}
      </p>
      <FieldInput v-for="field in fields" :key="field.key" :field="field" />
      <label v-if="smsOffered" class="kiosk-check" data-field="sms_consent">
        <input v-model="store.smsConsent" type="checkbox" name="sms_consent" />
        {{ t("kiosk.sms_consent") }}
      </label>
      <label v-if="remindersOffered" class="kiosk-check" data-field="sms_reminders">
        <input v-model="store.smsReminders" type="checkbox" name="sms_reminders" />
        {{ t("kiosk.sms_reminders_consent") }}
      </label>
      <div v-if="group" class="field kiosk-field" data-field="participants_count">
        <label for="field-participants">{{ t("kiosk.participants") }} *</label>
        <input
          id="field-participants"
          type="number"
          inputmode="numeric"
          min="1"
          max="500"
          required
          :value="store.participants ?? ''"
          @input="store.participants = Number(($event.target as HTMLInputElement).value) || null"
        />
        <p v-if="store.errors.participants_count" class="kiosk-error" role="alert">
          {{ store.errors.participants_count }}
        </p>
      </div>
      <button
        type="submit"
        class="kiosk-choice kiosk-choice--primary"
        :disabled="!complete || store.submitting"
      >
        {{ t("common.continue") }}
      </button>
    </form>
    <PrivacyNotice />
  </KioskFrame>
</template>
