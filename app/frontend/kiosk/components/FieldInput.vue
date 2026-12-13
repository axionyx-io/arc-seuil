<script setup lang="ts">
import { computed } from "vue";
import { useI18n } from "vue-i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { tr } from "@/kiosk/lib/translate";
import type { KioskField } from "@/kiosk/types";
// Champ du formulaire défini par l'administrateur (ADM-05), saisi au doigt : zones ≥ 44 px, police ≥ 18 px.
const props = defineProps<{ field: KioskField }>();
const { t } = useI18n();
const store = useKioskStore();
const id = computed(() => `field-${props.field.key}`);
const label = computed(() => tr(props.field.label_i18n, store.locale, props.field.key));
const value = computed(() => store.values[props.field.key]);
const inputType = computed(() =>
  props.field.kind === "date"
    ? "date"
    : props.field.key === "email"
      ? "email"
      : props.field.key === "phone"
        ? "tel"
        : "text",
);
const autocomplete: Record<string, string> = {
  first_name: "given-name",
  last_name: "family-name",
  company: "organization",
  email: "email",
  phone: "tel",
};
</script>
<template>
  <div class="field kiosk-field" :data-field="field.key">
    <label v-if="field.kind !== 'boolean'" :for="id">
      {{ label }}<span v-if="field.required" aria-hidden="true"> *</span>
    </label>
    <select
      v-if="field.kind === 'list'"
      :id="id"
      :required="field.required"
      :value="value ?? ''"
      @change="store.setValue(field.key, ($event.target as HTMLSelectElement).value)"
    >
      <option value="" disabled>{{ t("kiosk.choose") }}</option>
      <option v-for="option in field.options" :key="option.value" :value="option.value">
        {{ tr(option.label_i18n, store.locale, option.value) }}
      </option>
    </select>
    <!-- Oui/non OBLIGATOIRE : deux choix, « Non » est une réponse (audit neutre du 26/11 : une case obligatoire ne
         pouvait qu'être cochée). Facultatif : la case seule. -->
    <fieldset v-else-if="field.kind === 'boolean' && field.required" class="kiosk-yes-no">
      <legend>{{ label }}<span aria-hidden="true"> *</span></legend>
      <label class="check">
        <input type="radio" :name="id" :checked="value === true" @change="store.setValue(field.key, true)" />
        {{ t("kiosk.answer_yes") }}
      </label>
      <label class="check">
        <input
          type="radio"
          :name="id"
          :checked="value === false"
          @change="store.setValue(field.key, false)"
        />
        {{ t("kiosk.answer_no") }}
      </label>
    </fieldset>
    <label v-else-if="field.kind === 'boolean'" class="check" :for="id">
      <input
        :id="id"
        type="checkbox"
        :checked="value === true"
        @change="store.setValue(field.key, ($event.target as HTMLInputElement).checked)"
      />
      {{ label }}<span v-if="field.required" aria-hidden="true"> *</span>
    </label>
    <input
      v-else
      :id="id"
      :type="inputType"
      :required="field.required"
      :autocomplete="autocomplete[field.key] ?? 'off'"
      maxlength="200"
      :value="value ?? ''"
      @input="store.setValue(field.key, ($event.target as HTMLInputElement).value)"
    />
    <p v-if="store.errors[field.key]" class="kiosk-error" role="alert">{{ store.errors[field.key] }}</p>
  </div>
</template>
