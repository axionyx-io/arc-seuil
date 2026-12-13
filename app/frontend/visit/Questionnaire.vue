<script setup lang="ts">
import FileInput from "@/components/FileInput.vue";
import { reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import { shrinkImage } from "@/lib/imageShrink";
import type { VisitQuestionnaire } from "@/visit/types";
// Questionnaire de pré-visite et dépôt de documents (VIS-13) : champs personnalisés du type et un fichier par demande
// (PDF, JPEG ou PNG, 5 Mo au plus) ; le serveur contrôle tout (octets de tête, taille, champs obligatoires). Une photo
// de téléphone est réduite avant l'envoi (2400 px, JPEG), puis ré-encodée sans métadonnées par le serveur.
const props = defineProps<{ questionnaire: VisitQuestionnaire; locale: string }>();
const { t } = useI18n();
const answers = reactive<Record<string, string | boolean>>({ ...props.questionnaire.answers });
const files = reactive<Record<string, File | null>>({});
const documents = ref(props.questionnaire.documents);
const errors = ref<Record<string, string>>({});
const done = ref(false);
const busy = ref(false);
const tooLarge = ref<string[]>([]);
const preparing = ref(0);
async function pick(key: string, event: Event) {
  const picked = (event.target as HTMLInputElement).files?.[0] ?? null;
  tooLarge.value = tooLarge.value.filter((k) => k !== key);
  preparing.value += 1;
  try {
    const file = picked ? await shrinkImage(picked, props.questionnaire.max_bytes) : null;
    if (file && file.size > props.questionnaire.max_bytes) tooLarge.value = [...tooLarge.value, key];
    files[key] = file;
  } finally {
    preparing.value -= 1;
  }
}
async function submit() {
  busy.value = true;
  errors.value = {};
  const body = new FormData();
  Object.entries(answers).forEach(([key, value]) => body.append(`answers[${key}]`, String(value)));
  Object.entries(files).forEach(([key, file]) => file && body.append(`documents[${key}]`, file));
  try {
    const result = await api<{ questionnaire: Pick<VisitQuestionnaire, "documents"> }>(
      `${window.location.pathname}/questionnaire?locale=${props.locale}`,
      { method: "POST", body },
    );
    documents.value = result.questionnaire.documents;
    done.value = true;
  } catch (e) {
    const fields = (e as { payload?: { fields?: Record<string, string> } }).payload?.fields;
    errors.value = fields ?? { _base: errorMessage(e, t("common.error"), t("common.error")) };
  } finally {
    busy.value = false;
  }
}
</script>
<template>
  <p v-if="done" class="flash flash--notice" role="status" data-testid="questionnaire-done">
    {{ t("visit.questionnaire_done") }}
  </p>
  <form v-else class="form" data-testid="questionnaire-form" @submit.prevent="submit">
    <div v-for="field in questionnaire.fields" :key="field.key" class="field">
      <!-- Oui/non obligatoire : deux choix, « Non » est une réponse (audit neutre du 26/11). -->
      <fieldset v-if="field.kind === 'boolean' && field.required" class="yes-no">
        <legend>{{ field.label }}<span> *</span></legend>
        <label class="check"
          ><input v-model="answers[field.key]" type="radio" :name="`q-${field.key}`" :value="true" />
          {{ t("kiosk.answer_yes") }}</label
        >
        <label class="check"
          ><input v-model="answers[field.key]" type="radio" :name="`q-${field.key}`" :value="false" />
          {{ t("kiosk.answer_no") }}</label
        >
      </fieldset>
      <label v-else-if="field.kind === 'boolean'" class="check">
        <input v-model="answers[field.key]" type="checkbox" />
        {{ field.label }}<span v-if="field.required"> *</span>
      </label>
      <template v-else>
        <label :for="`q-${field.key}`">{{ field.label }}<span v-if="field.required"> *</span></label>
        <select
          v-if="field.kind === 'list'"
          :id="`q-${field.key}`"
          v-model="answers[field.key]"
          :required="field.required"
        >
          <option value="" disabled>{{ t("kiosk.choose") }}</option>
          <option v-for="option in field.options" :key="option.value" :value="option.value">
            {{ option.label }}
          </option>
        </select>
        <input
          v-else
          :id="`q-${field.key}`"
          v-model="answers[field.key]"
          :type="field.kind === 'date' ? 'date' : 'text'"
          :required="field.required"
          maxlength="200"
        />
      </template>
      <p v-if="errors[field.key]" class="flash flash--alert" role="alert">{{ errors[field.key] }}</p>
    </div>
    <div v-for="document in documents" :key="document.key" class="field">
      <label :for="`d-${document.key}`">
        {{ document.label }}<span v-if="document.required && !document.uploaded"> *</span>
        <span v-if="document.uploaded" class="muted"> — {{ t("visit.document_uploaded") }}</span>
      </label>
      <FileInput
        :id="`d-${document.key}`"
        accept="application/pdf,image/jpeg,image/png"
        @change="pick(document.key, $event)"
      />
      <p v-if="tooLarge.includes(document.key)" class="flash flash--alert" role="alert">
        {{ t("visit.document_too_large") }}
      </p>
      <p v-if="errors[`document_${document.key}`]" class="flash flash--alert" role="alert">
        {{ errors[`document_${document.key}`] }}
      </p>
    </div>
    <p class="muted">{{ t("visit.documents_hint") }}</p>
    <p v-if="errors._base" class="flash flash--alert" role="alert">{{ errors._base }}</p>
    <button type="submit" class="button" :disabled="busy || preparing > 0 || tooLarge.length > 0">
      {{ t("visit.questionnaire_send") }}
    </button>
  </form>
</template>
