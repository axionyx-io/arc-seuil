<script setup lang="ts">
// Palette des étapes (V2-14) : touchez une étape (ou Entrée) pour l'insérer après la station choisie ; ou glissez-la
// sur un point de la ligne (souris : dès le déplacement ; doigt : appui long de 350 ms, pour ne pas gêner le défilement).
import { onBeforeUnmount } from "vue";
import { useI18n } from "vue-i18n";

defineProps<{ steps: string[]; canBranch: boolean; disabled?: boolean }>();
const emit = defineEmits<{
  add: [step: string, pointer: boolean];
  drag: [step: string, event: PointerEvent];
}>();
const { t } = useI18n();

const LONG_PRESS_MS = 350;
let timer: number | undefined;
// Annulé au démontage (11/12, Axionyx 12h11) : aucun glisser lancé après avoir quitté l'écran.
onBeforeUnmount(() => window.clearTimeout(timer));

function onPointerDown(step: string, event: PointerEvent) {
  if (event.button !== 0) return;
  if (event.pointerType === "mouse") {
    const startX = event.clientX;
    const startY = event.clientY;
    const onMove = (move: PointerEvent) => {
      if (Math.abs(move.clientX - startX) + Math.abs(move.clientY - startY) < 6) return;
      cleanup();
      emit("drag", step, move);
    };
    const cleanup = () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", cleanup);
    };
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", cleanup);
    return;
  }
  window.clearTimeout(timer);
  timer = window.setTimeout(() => emit("drag", step, event), LONG_PRESS_MS);
  const cancel = () => {
    window.clearTimeout(timer);
    window.removeEventListener("pointerup", cancel);
    window.removeEventListener("pointercancel", cancel);
  };
  window.addEventListener("pointerup", cancel);
  window.addEventListener("pointercancel", cancel);
}
</script>

<template>
  <div
    class="journeys-palette"
    role="group"
    :aria-label="t('app.journeys.palette_label')"
    data-testid="journey-palette"
  >
    <button
      v-for="step in steps"
      :key="step"
      type="button"
      class="journeys-tile"
      :disabled="disabled"
      :data-step="step"
      @click="emit('add', step, $event.detail > 0)"
      @pointerdown="onPointerDown(step, $event)"
    >
      {{ t(`app.journeys.steps.${step}`) }}
    </button>
    <button
      v-if="canBranch"
      type="button"
      class="journeys-tile journeys-tile--branch"
      :disabled="disabled"
      data-step="branch"
      @click="emit('add', 'branch', $event.detail > 0)"
      @pointerdown="onPointerDown('branch', $event)"
    >
      {{ t("app.journeys.add_branch") }}
    </button>
  </div>
</template>
