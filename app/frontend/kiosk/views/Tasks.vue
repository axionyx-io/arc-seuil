<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import { isRateLimited, WAIT_MS } from "@/kiosk/lib/scan_errors";
// Liste de tâches de l'intervenant (VIS-11) : checklist sécurité et EPI, à cocher avant l'arrivée ; écran sauté si rien
// n'est à confirmer (confirmé par lien, ou type sans tâche). Sans les tâches obligatoires, l'arrivée est refusée :
// « Adressez-vous à l'accueil » (Q-L3-8).
const { t } = useI18n();
const store = useKioskStore();
const loading = ref(true);
const failed = ref(false);
// Limite de débit de la tablette : « Patientez quelques secondes », nouvel essai seul après WAIT_MS (jamais « Adressez-vous
// à l'accueil » pour un 429).
const waiting = ref(false);
const refused = ref(false);
const ready = computed(() =>
  (store.tasks ?? []).every((task) => !task.required || store.confirmedTasks.includes(task.id)),
);
// Annulé au démontage (11/12, Axionyx 12h11) : aucun effet après avoir quitté l'écran.
let retryTimer: ReturnType<typeof setTimeout> | undefined;
// Écran quitté PENDANT la requête (revue de code 11:23) : sa réponse, succès ou 429, n'a plus aucun effet (ni relance ni avance).
let gone = false;
async function load() {
  waiting.value = false;
  try {
    const tasks = await store.loadTasks();
    if (gone) return;
    loading.value = false;
    if (tasks.length === 0) await store.advance();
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
  clearTimeout(retryTimer);
});
</script>
<template>
  <KioskFrame :title="t('kiosk.tasks_title')" back @back="store.back()">
    <p v-if="loading" class="kiosk-hint">{{ t("common.loading") }}</p>
    <p v-else-if="waiting" class="kiosk-hint" role="status">{{ t("kiosk.wait_seconds") }}</p>
    <p v-else-if="failed || refused" class="kiosk-error" role="alert" data-testid="tasks-refused">
      {{ t("kiosk.degraded") }}
    </p>
    <template v-else-if="store.tasks?.length">
      <p class="kiosk-hint">{{ t("kiosk.tasks_intro") }}</p>
      <ul class="kiosk-tasks" data-testid="tasks">
        <li v-for="task in store.tasks" :key="task.id">
          <label class="kiosk-check">
            <input
              type="checkbox"
              :checked="store.confirmedTasks.includes(task.id)"
              :data-task="task.id"
              @change="store.toggleTask(task.id)"
            />
            <span>{{ task.label }}</span>
            <span v-if="task.required" class="kiosk-required">{{ t("kiosk.tasks_required") }}</span>
          </label>
        </li>
      </ul>
      <p v-if="store.errors.tasks" class="kiosk-error" role="alert">{{ store.errors.tasks }}</p>
      <button
        type="button"
        class="kiosk-choice kiosk-choice--primary"
        data-testid="tasks-confirm"
        :disabled="!ready || store.submitting"
        @click="store.advance()"
      >
        {{ t("kiosk.tasks_confirm") }}
      </button>
      <button type="button" class="kiosk-choice" data-testid="tasks-cannot" @click="refused = true">
        {{ t("kiosk.tasks_cannot") }}
      </button>
    </template>
  </KioskFrame>
</template>
