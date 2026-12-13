<script setup lang="ts">
import { useI18n } from "vue-i18n";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
// Réseau coupé (KIO-15) : la saisie en cours est effacée et le visiteur est orienté vers l'accueil ; le kiosque
// revient de lui-même à l'accueil quand le réseau revient.
const { t } = useI18n();
</script>
<template>
  <KioskFrame :title="t('kiosk.offline_title')">
    <p class="kiosk-degraded" role="alert" data-testid="offline">{{ t("kiosk.degraded") }}</p>
  </KioskFrame>
</template>
