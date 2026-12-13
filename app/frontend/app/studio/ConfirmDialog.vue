<script setup lang="ts">
// Confirmation modale du Studio (V2-18, verdict maquette M6) : dit ce qui part ou ce qui s'annule, en une phrase ;
// boutons nommés par leur effet. <dialog> natif : focus piégé, Échap = retour sans effet.
import { onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { openDialog } from "@/lib/dialog";

defineProps<{ title: string; message: string; confirm: string; danger?: boolean; alternative?: string }>();
const emit = defineEmits<{ confirm: []; alternative: []; close: [] }>();
const { t } = useI18n();
const dialog = ref<HTMLDialogElement | null>(null);
onMounted(() => openDialog(dialog.value));
function choose(event: "confirm" | "alternative") {
  if (event === "confirm") emit("confirm");
  else emit("alternative");
  dialog.value?.close();
}
</script>

<template>
  <dialog
    ref="dialog"
    class="studio-dialog studio-dialog--small"
    aria-labelledby="confirm-title"
    @close="emit('close')"
  >
    <div class="studio-dialog__body">
      <h2 id="confirm-title">{{ title }}</h2>
      <p>{{ message }}</p>
      <div class="studio-actions studio-actions--end">
        <button type="button" class="button button--ghost" @click="dialog?.close()">
          {{ t("app.studio.back") }}
        </button>
        <button v-if="alternative" type="button" class="button button--ghost" @click="choose('alternative')">
          {{ alternative }}
        </button>
        <button
          type="button"
          class="button"
          :class="{ 'button--danger': danger }"
          data-testid="confirm"
          @click="choose('confirm')"
        >
          {{ confirm }}
        </button>
      </div>
    </div>
  </dialog>
</template>
