<script setup lang="ts">
import { computed } from "vue";
import { useI18n } from "vue-i18n";
import Icon from "@/components/Icon.vue";
// État d'une visite : couleur d'état ET icône ET libellé, jamais la couleur seule (ADR-0027, WCAG 1.4.1).
// « En retard » (point 21, 27/11) : visite attendue dont la plage est passée, d'après l'indicateur `late` calculé par le
// serveur à son heure ; affichage seulement, la visite reste « expected » jusqu'au soir (REC-01).
const props = defineProps<{
  status: "expected" | "arrived" | "left" | "cancelled" | "no_show" | "pending_approval";
  late?: boolean;
}>();
const { t } = useI18n();
const STYLE = {
  expected: ["badge-maybe", "clock"],
  late: ["badge-maybe", "alert"],
  arrived: ["badge-ok", "check"],
  left: ["", "logout"],
  cancelled: ["badge-alert", "x"],
  no_show: ["badge-alert", "minus"],
  pending_approval: ["badge-maybe", "eye"], // VIS-16 : jamais « Attendue » (audit neutre du 26/11)
} as const;
const shown = computed(() => (props.status === "expected" && props.late ? "late" : props.status));
const style = computed(() => STYLE[shown.value]);
</script>
<template>
  <span class="badge" :class="style[0]" :data-status="shown">
    <Icon :name="style[1]" :size="16" />{{ t(`app.visits.statuses.${shown}`) }}
  </span>
</template>
