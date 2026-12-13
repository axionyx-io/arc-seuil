<script setup lang="ts">
import { useI18n } from "vue-i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { tr } from "@/kiosk/lib/translate";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
// Visiteur sans rendez-vous : choix de son type (ADM-04), qui détermine le parcours.
const { t } = useI18n();
const store = useKioskStore();
</script>
<template>
  <KioskFrame :title="t('kiosk.choose_type')" back @back="store.back()">
    <button
      v-for="type in store.visitorTypes"
      :key="type.public_id"
      type="button"
      class="kiosk-choice"
      :data-type="type.key"
      @click="store.chooseType(type.public_id)"
    >
      {{ tr(type.name_i18n, store.locale, type.key) }}
    </button>
  </KioskFrame>
</template>
