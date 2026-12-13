<script setup lang="ts">
import { computed, reactive, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { tr } from "@/kiosk/lib/translate";
import VisitHostPicker from "@/app/components/VisitHostPicker.vue";
import type { DeskVisitorType, HostRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Visiteur sans rendez-vous enregistré par la réception (REC-04) : type, champs visibles du formulaire du type
// (mêmes règles qu'au kiosque, vérifiées par le serveur), hôte de l'entité, nombre de participants d'un groupe.
const props = defineProps<{ site: string; errors: Record<string, string> }>();
const emit = defineEmits<{
  (
    e: "submit",
    value: {
      visitor_type: string;
      answers: Record<string, unknown>;
      host: string;
      participants_count?: number;
    },
  ): void;
  (e: "cancel"): void;
}>();
const { t, locale } = useI18n();
const types = ref<DeskVisitorType[]>([]);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer » ; avant, un formulaire sans
// aucun type de visiteur, en silence (erreur non rattrapée).
const loadError = ref<unknown>(null);
const typeId = ref("");
const answers = reactive<Record<string, unknown>>({});
const host = ref<HostRow | null>(null);
const participants = ref(2);
const type = computed(() => types.value.find((candidate) => candidate.public_id === typeId.value));
async function load() {
  try {
    types.value = (
      await api<{ visitor_types: DeskVisitorType[] }>(
        `/app/check_ins/new?site=${encodeURIComponent(props.site)}`,
      )
    ).visitor_types;
    loadError.value = null;
  } catch (e) {
    types.value = [];
    loadError.value = e;
  }
  typeId.value = types.value[0]?.public_id ?? "";
}
watch(() => props.site, load, { immediate: true });
function submit() {
  if (!type.value) return;
  emit("submit", {
    visitor_type: type.value.public_id,
    answers: { ...answers },
    host: host.value?.login ?? "",
    ...(type.value.group_visit ? { participants_count: participants.value } : {}),
  });
}
</script>
<template>
  <form class="panel form" data-testid="desk-walk-in" @submit.prevent="submit">
    <h3>{{ t("app.desk.walk_in") }}</h3>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <div class="field">
      <label for="desk-type">{{ t("app.visits.type") }}</label>
      <select id="desk-type" v-model="typeId">
        <option v-for="candidate in types" :key="candidate.public_id" :value="candidate.public_id">
          {{ tr(candidate.name_i18n, locale, candidate.key) }}
        </option>
      </select>
    </div>
    <template v-if="type">
      <div v-for="field in type.fields" :key="field.key" class="field" :data-field="field.key">
        <label v-if="field.kind !== 'boolean'" :for="`desk-${field.key}`">
          {{ tr(field.label_i18n, locale, field.key)
          }}<span v-if="field.required" aria-hidden="true"> *</span>
        </label>
        <select v-if="field.kind === 'list'" :id="`desk-${field.key}`" v-model="answers[field.key]">
          <option v-for="option in field.options" :key="option.value" :value="option.value">
            {{ tr(option.label_i18n, locale, option.value) }}
          </option>
        </select>
        <label v-else-if="field.kind === 'boolean'" class="check">
          <input :id="`desk-${field.key}`" v-model="answers[field.key]" type="checkbox" />
          {{ tr(field.label_i18n, locale, field.key) }}
        </label>
        <input
          v-else
          :id="`desk-${field.key}`"
          v-model="answers[field.key]"
          :type="field.kind === 'date' ? 'date' : field.key === 'email' ? 'email' : 'text'"
        />
        <p v-if="props.errors[field.key]" class="error">{{ props.errors[field.key] }}</p>
      </div>
      <div v-if="type.group_visit" class="field">
        <label for="desk-participants">{{ t("app.visits.participants_label") }}</label>
        <input id="desk-participants" v-model.number="participants" type="number" min="1" max="500" />
      </div>
      <p v-if="host" data-testid="desk-host">{{ host.name }}</p>
      <VisitHostPicker input-id="desk-host-search" @pick="host = $event" />
      <p v-if="props.errors.host" class="error">{{ props.errors.host }}</p>
    </template>
    <div class="actions">
      <button type="submit" class="button" :disabled="!host">{{ t("app.desk.confirm_arrival") }}</button>
      <button type="button" class="link" @click="emit('cancel')">{{ t("app.desk.cancel") }}</button>
    </div>
  </form>
</template>
