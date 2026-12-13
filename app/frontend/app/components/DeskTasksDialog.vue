<script setup lang="ts">
import { computed, ref } from "vue";
import { useI18n } from "vue-i18n";
import FocusPanel from "@/app/components/FocusPanel.vue";
import type { DeskTask } from "@/app/types";
// Tâches obligatoires de l'intervenant au poste d'accueil (VIS-11, Q-L3-8) : la réception les passe en revue avec le
// visiteur, coche chacune, puis enregistre l'arrivée (confirmation « desk », journalisée).
const props = defineProps<{ tasks: DeskTask[] }>();
const emit = defineEmits<{ (e: "submit"): void; (e: "cancel"): void }>();
const { t } = useI18n();
const checked = ref<string[]>([]);
const ready = computed(() => props.tasks.every((task) => !task.required || checked.value.includes(task.id)));
</script>
<template>
  <FocusPanel :title="t('app.desk.tasks_title')" testid="desk-tasks" @cancel="emit('cancel')">
    <p class="muted">{{ t("app.desk.tasks_intro") }}</p>
    <label v-for="task in props.tasks" :key="task.id" class="check">
      <input v-model="checked" type="checkbox" :value="task.id" />
      {{ task.label }}
      <strong v-if="task.required"> ({{ t("kiosk.tasks_required") }})</strong>
    </label>
    <div class="actions">
      <button type="button" class="button" :disabled="!ready" @click="emit('submit')">
        {{ t("app.desk.confirm_arrival") }}
      </button>
      <button type="button" class="link" @click="emit('cancel')">{{ t("app.desk.cancel") }}</button>
    </div>
  </FocusPanel>
</template>
