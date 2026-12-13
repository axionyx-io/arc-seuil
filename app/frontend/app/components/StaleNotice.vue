<script setup lang="ts">
// Liste en direct dont la relecture a échoué : la dernière liste reçue
// reste à l'écran (à l'Urgence, la vider serait pire : c'est peut-être la seule liste qu'on a), mais elle dit de quand
// elle date, à l'heure du SITE (heure du serveur au moment de la lecture, jamais l'horloge du poste), avec son âge qui
// court ; les lignes sont atténuées (classe live-stale posée par l'écran, aria-describedby vers cette phrase).
// Choix : marquer plutôt que vider ou griser seul — vider ferait croire « personne sur site » ; griser sans heure ne dit
// pas de quand date la liste ni si l'écart compte.
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { formatTimeInZone } from "@/lib/datetime";

const props = defineProps<{ id: string; at: string; receivedAt: number; timeZone: string }>();
const { t, locale } = useI18n();
const now = ref(Date.now());
let timer: ReturnType<typeof setInterval> | undefined;
onMounted(() => (timer = setInterval(() => (now.value = Date.now()), 15_000)));
onBeforeUnmount(() => clearInterval(timer));
const minutes = computed(() => Math.max(0, Math.floor((now.value - props.receivedAt) / 60_000)));
const time = computed(() => formatTimeInZone(props.at, locale.value, props.timeZone));
</script>
<template>
  <p :id="id" class="live-stale-notice" data-testid="stale-notice">
    <strong>{{ t("app.live.stale", { time }) }}</strong>
    {{ t("app.live.stale_age", { count: minutes }, minutes) }}
    <slot />
  </p>
</template>
