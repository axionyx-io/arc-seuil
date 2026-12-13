<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { useKioskStore } from "@/kiosk/stores/kiosk";
// Enregistrement sans contact (KIO-14) : la tablette affiche un QR à usage unique, valable 10 minutes, que le visiteur
// scanne pour faire le parcours sur son téléphone. La tablette ne reçoit rien en retour : elle n'affiche que le QR, qui
// disparaît au toucher de « Fermer » ou au retour à l'accueil après 5 min sans geste (V2-5 : plus de fermeture après
// 60 s, aucun compte à rebours ; minuteur unique du store, dont chaque retour à l'accueil change l'époque).
const emit = defineEmits<{ (e: "close"): void }>();
const { t } = useI18n();
// Panneau ouvert : la tablette n'applique pas de nouvelle version pendant qu'on le lit (contrôle de code m1).
const store = useKioskStore();
onMounted(() => store.panelOpened());
onBeforeUnmount(() => store.panelClosed());
const qr = ref<string | null>(null);
const failed = ref(false);
watch(
  () => store.epoch,
  () => emit("close"),
);
onMounted(async () => {
  try {
    qr.value = (await api<{ qr: string }>("/kiosk/remote", { method: "POST" })).qr;
  } catch {
    failed.value = true;
  }
});
</script>
<template>
  <div class="kiosk-remote" role="dialog" :aria-label="t('kiosk.remote.title')" data-testid="remote-qr">
    <h2>{{ t("kiosk.remote.title") }}</h2>
    <p v-if="failed" class="kiosk-notice">{{ t("kiosk.remote.failed") }}</p>
    <template v-else-if="qr">
      <img :src="qr" :alt="t('kiosk.remote.qr_alt')" class="kiosk-remote__qr" />
      <p class="kiosk-notice">{{ t("kiosk.remote.hint") }}</p>
    </template>
    <button type="button" class="kiosk-choice" data-action="close-remote" @click="emit('close')">
      {{ t("kiosk.remote.close") }}
    </button>
  </div>
</template>
