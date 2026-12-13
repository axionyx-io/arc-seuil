<script setup lang="ts">
import { ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import type { VisitSms } from "@/visit/types";

// Accord SMS du visiteur (NOT-07) : il choisit LUI-MÊME de recevoir le rappel de la veille et l'accès Wi-Fi par SMS,
// au numéro qu'il indique, ou retire son accord. Le numéro connu n'est jamais renvoyé en clair : il est rappelé masqué
// (« +41 •• ••• •• 67 »), au chargement comme après l'accord.
const props = defineProps<{ sms: VisitSms; locale: string }>();
const { t } = useI18n();
const optedIn = ref(props.sms.opted_in);
const phone = ref("");
const busy = ref(false);
const error = ref<string | null>(null);
const saved = ref<boolean | null>(null);
const phoneMasked = ref<string | null>(props.sms.phone_masked);

async function submit(consent: boolean) {
  busy.value = true;
  error.value = null;
  try {
    const result = await api<{ consent: boolean; phone_masked?: string }>(
      `${window.location.pathname}/sms?locale=${props.locale}`,
      {
        method: "POST",
        body: JSON.stringify({ consent, phone: consent ? phone.value : null }),
      },
    );
    optedIn.value = consent;
    phoneMasked.value = consent ? (result.phone_masked ?? null) : null;
    saved.value = consent;
    phone.value = "";
  } catch (e) {
    const fields = (e as { payload?: { fields?: Record<string, string> } }).payload?.fields;
    error.value = fields
      ? Object.values(fields).join(" ")
      : errorMessage(e, t("common.error"), t("common.error"));
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <section class="form" data-testid="sms-form">
    <p>{{ props.sms.reminder ? t("visit.sms_explain") : t("visit.sms_explain_wifi_only") }}</p>
    <p v-if="props.sms.durable && optedIn" class="muted" data-testid="sms-durable">
      {{ t("visit.sms_durable") }}
    </p>
    <p v-if="saved !== null" class="flash flash--notice" role="status" data-testid="sms-saved">
      {{
        saved
          ? props.sms.reminder
            ? t("visit.sms_saved")
            : t("visit.sms_saved_wifi_only")
          : t("visit.sms_withdrawn")
      }}
    </p>
    <p v-else-if="optedIn" class="muted" data-testid="sms-current">{{ t("visit.sms_current") }}</p>
    <p v-if="optedIn && phoneMasked" data-testid="sms-number">
      {{ t("visit.sms_number", { number: phoneMasked }) }}
    </p>
    <form class="form" @submit.prevent="submit(true)">
      <label for="sms-phone">{{ t("visit.sms_phone") }}</label>
      <input
        id="sms-phone"
        v-model="phone"
        type="tel"
        autocomplete="tel"
        inputmode="tel"
        data-testid="sms-phone"
        required
      />
      <p v-if="error" class="flash flash--alert" role="alert">{{ error }}</p>
      <button type="submit" class="button" :disabled="busy || phone.trim() === ''" data-testid="sms-accept">
        {{ t("visit.sms_accept") }}
      </button>
    </form>
    <button
      v-if="optedIn"
      type="button"
      class="button button--ghost"
      :disabled="busy"
      data-testid="sms-withdraw"
      @click="submit(false)"
    >
      {{ t("visit.sms_withdraw") }}
    </button>
  </section>
</template>
