<script setup lang="ts">
// Dialogue « Publier… » du Studio (V2-18, maquette coquille faisant foi) : créneau proposé (pré-choisi, motivé),
// maintenant, dans 10 min, dans N min, à une date et une heure du SITE. Une programmation existante est annoncée en tête
// (Modifier l'heure, Annuler) ; publier la remplace. Mode « reschedule » : même dialogue pour modifier l'heure.
// Dialogue modal natif (<dialog>) : focus piégé, Échap ferme, focus rendu au bouton d'origine.
import { computed, onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { openDialog } from "@/lib/dialog";
import { formatInZone } from "@/lib/datetime";
import { wallClockInZone } from "@/lib/zoned";
import {
  MINUTES_MAX,
  MINUTES_MIN,
  problemOf,
  requestOf,
  type DialogValues,
  type Mode,
} from "@/app/studio/publish";
import type { Overview, PublishWhen } from "@/app/studio/types";

// warnings : à vérifier avant de publier, mesuré par la tablette simulée (texte de l'accueil peu lisible…) ; jamais un refus.
const props = defineProps<{
  overview: Overview;
  serverNow: number;
  reschedule?: boolean;
  warnings?: string[];
}>();
const emit = defineEmits<{
  submit: [request: PublishWhen];
  close: [];
  editScheduled: [];
  cancelScheduled: [];
}>();
const { t, locale } = useI18n();
const dialog = ref<HTMLDialogElement | null>(null);
const zone = computed(() => props.overview.site.time_zone);
const today = wallClockInZone(new Date(props.serverNow).toISOString(), props.overview.site.time_zone);
const values = reactive<DialogValues>({
  mode: props.reschedule ? "at" : "suggested",
  minutes: "30",
  date: today.date,
  time: "20:00",
});
if (props.reschedule && props.overview.scheduled) {
  Object.assign(values, wallClockInZone(props.overview.scheduled.publish_at, zone.value));
}
const problem = computed(() => problemOf(values, props.serverNow, zone.value));
const blocked = computed(() => Object.keys(props.overview.draft.problems).length > 0 && !props.reschedule);
const suggestion = computed(() => props.overview.suggestion);
const suggestionReason = computed(() =>
  suggestion.value.basis === "default"
    ? t("app.studio.publish.reason_default")
    : t("app.studio.publish.reason_history", {
        hour: suggestion.value.after_hour === null ? "—" : `${suggestion.value.after_hour + 1}`,
        weeks: suggestion.value.weeks,
        weekday: t(`app.studio.weekdays.${suggestion.value.weekday}`),
      }),
);
const modes = computed<Mode[]>(() =>
  props.reschedule ? ["suggested", "in10", "in", "at"] : ["suggested", "now", "in10", "in", "at"],
);
const when = (iso: string) => formatInZone(iso, locale.value, zone.value, "long");

onMounted(() => openDialog(dialog.value));
function close() {
  dialog.value?.close();
}
function submit() {
  if (problem.value || blocked.value) return;
  emit("submit", requestOf(values, suggestion.value.at, zone.value));
  close();
}
</script>

<template>
  <dialog ref="dialog" class="studio-dialog" aria-labelledby="publish-title" @close="emit('close')">
    <form method="dialog" class="studio-dialog__body" @submit.prevent="submit">
      <h2 id="publish-title">
        {{ reschedule ? t("app.studio.publish.reschedule_title") : t("app.studio.publish.title") }}
      </h2>
      <p class="muted">
        {{
          t(
            "app.studio.publish.scope",
            { site: overview.site.name, count: overview.kiosks.length },
            overview.kiosks.length,
          )
        }}
        · {{ t("app.studio.publish.site_time", { zone: overview.site.time_zone }) }}
      </p>

      <div
        v-if="overview.scheduled && !reschedule"
        class="notice-info studio-notice--warn"
        data-testid="publish-existing"
      >
        <p>
          {{
            t("app.studio.publish.existing", {
              when: when(overview.scheduled.publish_at),
              number: overview.scheduled.number,
            })
          }}
        </p>
        <div class="studio-actions">
          <button
            type="button"
            class="button button--ghost"
            @click="
              close();
              emit('editScheduled');
            "
          >
            {{ t("app.studio.publish.edit_time") }}
          </button>
          <button
            type="button"
            class="button button--ghost"
            @click="
              close();
              emit('cancelScheduled');
            "
          >
            {{ t("app.studio.publish.cancel_scheduled") }}
          </button>
        </div>
      </div>

      <div v-if="blocked" class="notice-info studio-notice--alert" role="alert" data-testid="publish-blocked">
        <p>{{ t("app.studio.publish.blocked") }}</p>
        <ul>
          <li v-for="(list, part) in overview.draft.problems" :key="part">
            <strong>{{ t(`app.studio.parts.${part}`) }}</strong> : {{ list.join(" ; ") }}
          </li>
        </ul>
      </div>

      <div
        v-if="warnings?.length"
        class="notice-info studio-notice--warn"
        role="status"
        data-testid="publish-warnings"
      >
        <p>{{ t("app.studio.publish.warnings") }}</p>
        <ul>
          <li v-for="warning in warnings" :key="warning">{{ warning }}</li>
        </ul>
      </div>

      <fieldset class="studio-modes">
        <legend class="visually-hidden">{{ t("app.studio.publish.when") }}</legend>
        <div v-for="mode in modes" :key="mode" class="studio-mode" :data-mode="mode">
          <label class="studio-mode__choice">
            <input v-model="values.mode" type="radio" name="mode" :value="mode" />
            <span class="studio-mode__text">
              <span class="studio-mode__title">
                {{ t(`app.studio.publish.modes.${mode}`) }}
                <span v-if="mode === 'suggested'" class="badge">{{ t("app.studio.publish.advised") }}</span>
              </span>
              <span v-if="mode === 'suggested'" class="muted">
                {{ when(suggestion.at) }} — {{ suggestionReason }}
              </span>
              <span v-if="mode === 'now'" class="muted">{{ t("app.studio.publish.now_hint") }}</span>
            </span>
          </label>
          <div v-if="mode === 'in' && values.mode === 'in'" class="studio-mode__field">
            <label for="publish-minutes">{{ t("app.studio.publish.minutes") }}</label>
            <input
              id="publish-minutes"
              v-model="values.minutes"
              type="number"
              inputmode="numeric"
              :min="MINUTES_MIN"
              :max="MINUTES_MAX"
              :aria-invalid="problem === 'minutes'"
              aria-describedby="publish-problem"
            />
          </div>
          <div v-if="mode === 'at' && values.mode === 'at'" class="studio-mode__field">
            <label for="publish-date">{{ t("app.studio.publish.date") }}</label>
            <input
              id="publish-date"
              v-model="values.date"
              type="date"
              :aria-invalid="problem === 'time'"
              aria-describedby="publish-problem"
            />
            <label for="publish-time">{{ t("app.studio.publish.time") }}</label>
            <input
              id="publish-time"
              v-model="values.time"
              type="text"
              inputmode="numeric"
              maxlength="5"
              placeholder="HH:MM"
              :aria-invalid="problem === 'time'"
              aria-describedby="publish-problem"
            />
          </div>
        </div>
      </fieldset>

      <p id="publish-problem" class="error" role="status">
        <template v-if="problem === 'minutes'">
          {{ t("app.studio.publish.problem_minutes", { min: MINUTES_MIN, max: MINUTES_MAX }) }}
        </template>
        <template v-else-if="problem === 'time'">{{ t("app.studio.publish.problem_time") }}</template>
      </p>
      <p class="muted">{{ t("app.studio.publish.guarantee") }}</p>

      <div class="studio-actions studio-actions--end">
        <button type="button" class="button button--ghost" @click="close">{{ t("app.studio.close") }}</button>
        <button type="submit" class="button" :disabled="!!problem || blocked" data-testid="publish-submit">
          {{
            reschedule
              ? t("app.studio.publish.confirm_reschedule")
              : values.mode === "now"
                ? t("app.studio.publish.confirm_now")
                : overview.scheduled
                  ? t("app.studio.publish.confirm_replace")
                  : t("app.studio.publish.confirm_schedule")
          }}
        </button>
      </div>
    </form>
  </dialog>
</template>
