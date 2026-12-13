<script setup lang="ts">
import { onBeforeUnmount, ref } from "vue";
// Bouton à maintenir (Q-L2-7) : l'action part après un appui continu de `ms` millisecondes (souris, doigt ou clavier),
// un seul geste et pas de boîte de dialogue ; relâcher avant annule. La progression est visible et annoncée.
const props = withDefaults(defineProps<{ ms?: number; label: string; hint: string }>(), { ms: 1500 });
const emit = defineEmits<{ (e: "confirm"): void }>();
const progress = ref(0);
let started = 0;
let frame: number | undefined;
function tick(now: number) {
  progress.value = Math.min(1, (now - started) / props.ms);
  if (progress.value >= 1) {
    stop();
    emit("confirm");
    return;
  }
  frame = requestAnimationFrame(tick);
}
function start(event: Event) {
  event.preventDefault();
  if (frame !== undefined) return;
  started = performance.now();
  frame = requestAnimationFrame(tick);
}
function stop() {
  if (frame !== undefined) cancelAnimationFrame(frame);
  frame = undefined;
  progress.value = 0;
}
onBeforeUnmount(stop);
</script>
<template>
  <button
    type="button"
    class="hold-button"
    :style="{ '--hold': progress }"
    data-testid="hold-button"
    @pointerdown="start"
    @pointerup="stop"
    @pointerleave="stop"
    @pointercancel="stop"
    @keydown.space="start"
    @keydown.enter="start"
    @keyup.space="stop"
    @keyup.enter="stop"
    @contextmenu.prevent
  >
    <span class="hold-button__fill" aria-hidden="true"></span>
    <!-- Nom accessible tiré du texte visible (WCAG 2.5.3, axe « label-content-name-mismatch ») : libellé puis consigne. -->
    <span class="hold-button__label">{{ label }}</span
    >{{ " " }}<small>{{ hint }}</small>
  </button>
</template>
