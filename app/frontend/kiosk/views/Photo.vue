<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, ref } from "vue";
import { useI18n } from "vue-i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { tr } from "@/kiosk/lib/translate";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
// Photo du visiteur par la caméra frontale de l'iPad (KIO-11, RGPD-03) : consentement EXPLICITE d'abord (case non
// cochée par défaut, texte de l'entité), puis prise et reprise ; « Continuer sans photo » est toujours possible et ne
// bloque jamais l'arrivée. L'image reste en mémoire de la tablette jusqu'à l'arrivée, puis est effacée (KIO-08).
const { t } = useI18n();
const store = useKioskStore();
const consentText = computed(() => tr(store.tenant?.photo_consent, store.locale, ""));
const video = ref<HTMLVideoElement | null>(null);
const cameraError = ref(false);
// Bouton « Prendre la photo » actif seulement quand l'image de la caméra arrive.
const ready = ref(false);
let stream: MediaStream | null = null;
function stop() {
  stream?.getTracks().forEach((track) => track.stop());
  stream = null;
}
async function start() {
  cameraError.value = false;
  ready.value = false;
  try {
    stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: "user" }, audio: false });
    await nextTick(); // la balise <video> n'existe qu'une fois le consentement affiché
    if (video.value) {
      video.value.srcObject = stream;
      await video.value.play();
    }
  } catch {
    cameraError.value = true;
  }
}
function toggleConsent(event: Event) {
  store.photoConsent = (event.target as HTMLInputElement).checked;
  store.touch();
  if (store.photoConsent) void start();
  else {
    stop();
    store.photo = null;
  }
}
// Image réduite côté tablette (640 px) ; le serveur la ré-encode et retire toute métadonnée.
function take() {
  const source = video.value;
  if (!source || !source.videoWidth) return;
  const scale = Math.min(1, 640 / Math.max(source.videoWidth, source.videoHeight));
  const canvas = document.createElement("canvas");
  canvas.width = Math.round(source.videoWidth * scale);
  canvas.height = Math.round(source.videoHeight * scale);
  canvas.getContext("2d")?.drawImage(source, 0, 0, canvas.width, canvas.height);
  store.photo = canvas.toDataURL("image/jpeg", 0.85);
  stop();
  store.touch();
}
function retake() {
  store.photo = null;
  void start();
}
async function withoutPhoto() {
  stop();
  store.photo = null;
  store.photoConsent = false;
  await store.advance();
}
async function confirm() {
  await store.advance();
}
onBeforeUnmount(stop);
</script>
<template>
  <KioskFrame :title="t('kiosk.photo_title')" back @back="store.back()">
    <label class="kiosk-check" data-testid="photo-consent">
      <input type="checkbox" :checked="store.photoConsent" @change="toggleConsent" />
      <span>{{ consentText }}</span>
    </label>
    <template v-if="store.photoConsent">
      <p v-if="cameraError" class="kiosk-error" role="alert">{{ t("kiosk.photo_camera_error") }}</p>
      <img
        v-if="store.photo"
        :src="store.photo"
        class="kiosk-photo"
        data-testid="photo-preview"
        :alt="t('kiosk.photo_title')"
      />
      <video
        v-else
        v-show="!cameraError"
        ref="video"
        class="kiosk-photo"
        playsinline
        muted
        @playing="ready = true"
      ></video>
      <button
        v-if="!store.photo && !cameraError"
        type="button"
        class="kiosk-choice kiosk-choice--primary"
        data-testid="photo-take"
        :disabled="!ready"
        @click="take"
      >
        {{ t("kiosk.photo_take") }}
      </button>
      <template v-if="store.photo">
        <p v-if="store.errors.photo" class="kiosk-error" role="alert">{{ store.errors.photo }}</p>
        <button
          type="button"
          class="kiosk-choice kiosk-choice--primary"
          data-testid="photo-confirm"
          :disabled="store.submitting"
          @click="confirm"
        >
          {{ t("common.continue") }}
        </button>
        <button type="button" class="kiosk-choice" data-testid="photo-retake" @click="retake">
          {{ t("kiosk.photo_retake") }}
        </button>
      </template>
    </template>
    <button
      type="button"
      class="kiosk-choice"
      data-testid="photo-skip"
      :disabled="store.submitting"
      @click="withoutPhoto"
    >
      {{ t("kiosk.photo_skip") }}
    </button>
  </KioskFrame>
</template>
