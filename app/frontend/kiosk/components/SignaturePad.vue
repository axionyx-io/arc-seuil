<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref, useId } from "vue";
import { useI18n } from "vue-i18n";
import SignaturePad from "signature_pad";
// Signature au doigt (KIO-05) : tracé sur un canevas, exporté en PNG. Le canevas est vidé en quittant
// l'écran ou au retour à l'accueil (KIO-08) ; rien n'est conservé ailleurs que dans le store.
const emit = defineEmits<{ (e: "change", value: string | null): void }>();
const { t } = useI18n();
const canvas = ref<HTMLCanvasElement | null>(null);
let pad: SignaturePad | null = null;
let size = { width: 0, height: 0 };
// Redimensionnement (rotation, barre d'adresse mobile) : le tracé est conservé, mis à l'échelle de la nouvelle
// taille (PC3) ; seul un changement réel de taille du canevas le redessine.
function resize() {
  if (!canvas.value || !pad) return;
  const width = canvas.value.offsetWidth;
  const height = canvas.value.offsetHeight;
  if (width === size.width && height === size.height) return;
  const strokes = pad.toData();
  const scale = size.width && size.height ? Math.min(width / size.width, height / size.height) : 1;
  // Résolution 1:1 : image légère, décodée et ré-encodée côté serveur (SignaturePng).
  canvas.value.width = width;
  canvas.value.height = height;
  size = { width, height };
  pad.clear();
  if (strokes.length === 0) return;
  pad.fromData(
    strokes.map((stroke) => ({
      ...stroke,
      points: stroke.points.map((point) => ({ ...point, x: point.x * scale, y: point.y * scale })),
    })),
  );
  emit("change", pad.toDataURL("image/png"));
}
function clear() {
  pad?.clear();
  emit("change", null);
}
onMounted(() => {
  if (!canvas.value) return;
  pad = new SignaturePad(canvas.value, { penColor: "#1d2433", backgroundColor: "rgba(255,255,255,0)" });
  pad.addEventListener("endStroke", () =>
    emit("change", pad && !pad.isEmpty() ? pad.toDataURL("image/png") : null),
  );
  resize();
  window.addEventListener("resize", resize);
});
onBeforeUnmount(() => {
  window.removeEventListener("resize", resize);
  pad?.off();
  pad?.clear();
  pad = null;
  size = { width: 0, height: 0 };
});
defineExpose({ clear });
// Consigne liée au cadre (un identifiant par cadre : le poste d'accueil peut en montrer deux).
const labelId = `signature-label-${useId()}`;
</script>
<template>
  <div class="signature">
    <!-- Consigne VISIBLE au-dessus du cadre (refonte visuelle du 27/11 : un cadre vide sans mot ne disait pas quoi faire). -->
    <p :id="labelId" class="signature__label" data-testid="signature-label">{{ t("kiosk.sign_here") }}</p>
    <canvas
      ref="canvas"
      class="signature__canvas"
      data-testid="signature-pad"
      :aria-labelledby="labelId"
    ></canvas>
    <button type="button" class="link" @click="clear">{{ t("kiosk.sign_clear") }}</button>
  </div>
</template>
