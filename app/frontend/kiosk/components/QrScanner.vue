<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { repeatFilter } from "@/kiosk/lib/qr_repeat";
// Lecture du QR d'invitation par la caméra frontale (KIO-03, bibliothèque qr-scanner chargée à la demande).
// Le flux caméra est coupé dès que le composant disparaît (KIO-08). Un lecteur externe peut aussi transmettre
// la charge par l'événement « seuil:qr » (et les tests système l'injectent ainsi). Cadre de visée dessiné par notre CSS
// (.qr-scanner__frame) : celui de qr-scanner pose un attribut style, refusé par la CSP (revue du 12/11, T17).
const emit = defineEmits<{ (e: "decoded", value: string): void; (e: "unavailable"): void }>();
// Consigne affichée sous le cadre : celle de l'arrivée par défaut (QR de l'invitation) ; le départ passe la sienne (QR
// photographié au récapitulatif de l'arrivée ; refonte visuelle du 27/11 : la consigne parlait de l'invitation).
const props = withDefaults(defineProps<{ hint?: string }>(), { hint: "kiosk.qr_hint" });
const { t } = useI18n();
const video = ref<HTMLVideoElement | null>(null);
const active = ref(false);
let scanner: { stop(): void; destroy(): void } | null = null;
// Même contenu relu par la caméra : transmis une fois, puis seulement après 3 s sans l'avoir revu (qr_repeat.ts) ;
// caméra et lecteur externe (« seuil:qr ») passent par le même filtre. Un contenu différent passe aussitôt.
const fresh = repeatFilter();
function decoded(value: string) {
  if (value && fresh(value)) emit("decoded", value);
}
function onInjected(event: Event) {
  const value = (event as CustomEvent<string>).detail;
  if (typeof value === "string") decoded(value);
}
onMounted(async () => {
  window.addEventListener("seuil:qr", onInjected);
  if (!video.value || !navigator.mediaDevices?.getUserMedia) return emit("unavailable");
  try {
    const { default: QrScanner } = await import("qr-scanner");
    const instance = new QrScanner(video.value, (result) => decoded(result.data), {
      preferredCamera: "user",
      highlightScanRegion: false,
      highlightCodeOutline: false,
      returnDetailedScanResult: true,
    });
    scanner = instance;
    await instance.start();
    active.value = true;
  } catch {
    emit("unavailable");
  }
});
onBeforeUnmount(() => {
  window.removeEventListener("seuil:qr", onInjected);
  scanner?.stop();
  scanner?.destroy();
  scanner = null;
});
</script>
<template>
  <div class="qr-scanner" data-testid="qr-scanner">
    <div class="qr-scanner__frame">
      <video
        ref="video"
        class="qr-scanner__video"
        muted
        playsinline
        :aria-label="t('kiosk.qr_camera')"
      ></video>
    </div>
    <p v-if="!active" class="kiosk-hint">{{ t(props.hint) }}</p>
  </div>
</template>
