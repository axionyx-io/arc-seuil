<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { useRoute, useRouter } from "vue-router";
import { api, ApiError } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import { live, type LiveHandle } from "@/lib/cable";
import type { RollCallData, RollCallRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Appel nominal (URG-03) sur smartphone : point de rassemblement choisi (dans l'URL, jamais dans le stockage du
// navigateur), un toucher marque « en sécurité », synchronisé entre points par EvacuationChannel (repli 5 s), compteurs
// en sécurité / restants, bandeau EXERCICE impossible à manquer ; utilisable d'une main, cibles de 44 px au moins.
const props = defineProps<{ id: string }>();
const { t } = useI18n();
const route = useRoute();
const router = useRouter();
const data = ref<RollCallData | null>(null);
const query = ref("");
const fb = useActionFeedback();
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer » ; la dernière liste reçue reste
// affichée sous l'alerte, jamais « Personne à retrouver » à la place.
const loadError = ref<unknown>(null);
const connected = ref(false);
const busy = ref<string | null>(null);
let handle: LiveHandle | null = null;
const point = computed(() => (typeof route.query.point === "string" ? route.query.point : ""));
async function load() {
  try {
    data.value = await api<RollCallData>(`/app/evacuations/${props.id}/roll_call`);
    loadError.value = null;
  } catch (e) {
    // Évacuation lancée par une autre entité, terminée : elle n'est plus lisible (périmètre ramené à l'entité) ;
    // l'appel en cours passe en lecture seule sans plus rien recharger.
    if (e instanceof ApiError && e.status === 404 && data.value && !data.value.evacuation.ended_at) {
      data.value = {
        ...data.value,
        evacuation: { ...data.value.evacuation, ended_at: new Date().toISOString() },
      };
      return;
    }
    loadError.value = e;
  }
}
function choosePoint(key: string) {
  void router.replace({ query: { point: key } });
}
const rows = computed(() => {
  const needle = query.value.trim().toLowerCase();
  const list = (data.value?.rows ?? []).filter(
    (row) => !needle || `${row.visitor} ${row.company ?? ""}`.toLowerCase().includes(needle),
  );
  // Les personnes encore à retrouver d'abord.
  return [...list].sort(
    (a, b) => Number(Boolean(a.mark || a.left_at)) - Number(Boolean(b.mark || b.left_at)),
  );
});
async function toggle(row: RollCallRow) {
  if (!point.value || data.value?.evacuation.ended_at || busy.value) return;
  fb.clear();
  busy.value = row.check_in_id;
  try {
    if (row.mark) {
      await api(`/app/evacuations/${props.id}/roll_call/marks/${row.check_in_id}`, { method: "DELETE" });
    } else {
      await api(`/app/evacuations/${props.id}/roll_call/marks`, {
        method: "POST",
        body: JSON.stringify({ check_in: row.check_in_id, point: point.value }),
      });
    }
    await load();
  } catch (e) {
    // Échec sur la ligne touchée ; le succès se voit sur la ligne (étiquette « en sécurité »).
    if (e instanceof ApiError && e.status === 409)
      fb.failWith(`row:${row.check_in_id}`, t("app.roll_call.ended"));
    else fb.fail(`row:${row.check_in_id}`, e, t("common.not_found"));
  } finally {
    busy.value = null;
  }
}
onMounted(() => {
  void load();
  handle = live({ channel: "EvacuationChannel", evacuation: props.id }, () => void load(), {
    onStatus: (value) => (connected.value = value),
  });
});
onBeforeUnmount(() => handle?.stop());
</script>
<template>
  <section class="panel roll-call" data-testid="roll-call">
    <p v-if="data?.evacuation.drill" class="banner-drill" data-testid="banner-drill">
      {{ t("app.emergency.drill_banner") }}
    </p>
    <p v-else-if="data" class="banner-real">{{ t("app.emergency.real_banner") }}</p>
    <p v-if="data?.evacuation.ended_at" class="flash flash--notice" data-testid="ended">
      {{ t("app.roll_call.ended") }}
    </p>
    <LoadFailed v-if="loadError" :error="loadError" not-found @retry="load" />
    <div v-if="data" class="counters" data-testid="roll-call-counters" :data-live="connected">
      <p class="counter counter--safe">
        <strong data-testid="safe-count">{{ data.counts.safe }}</strong
        >{{ t("app.emergency.safe") }}
      </p>
      <p class="counter counter--missing">
        <strong data-testid="missing-count">{{ data.counts.missing }}</strong
        >{{ t("app.emergency.missing") }}
      </p>
    </div>
    <div v-if="data" class="point-choice" role="group" :aria-label="t('app.roll_call.point')">
      <button
        v-for="option in data.site.assembly_points"
        :key="option.key"
        type="button"
        class="button"
        :class="{ 'button--active': option.key === point }"
        :aria-pressed="option.key === point"
        :data-point="option.key"
        @click="choosePoint(option.key)"
      >
        {{ option.name }}
      </button>
    </div>
    <p v-if="data && !point" class="muted">{{ t("app.roll_call.choose_point") }}</p>
    <input
      v-if="data"
      v-model="query"
      class="roll-call__search"
      type="search"
      :aria-label="t('app.roll_call.search')"
      :placeholder="t('app.roll_call.search')"
    />
    <!-- Liste vide expliquée (point 21, 27/11) : personne sur site au lancement, ou recherche sans résultat. -->
    <p v-if="data && !loadError && !rows.length" class="muted" role="status" data-testid="roll-call-empty">
      {{
        data.rows.length ? t("app.roll_call.no_match", { query: query.trim() }) : t("app.roll_call.nobody")
      }}
    </p>
    <ul v-if="data" class="roll-call__list" data-testid="roll-call-rows">
      <li
        v-for="row in rows"
        :key="row.check_in_id"
        :data-check-in="row.check_in_id"
        :data-state="row.mark ? 'safe' : row.left_at ? 'left' : 'missing'"
      >
        <button
          type="button"
          class="roll-call__row"
          :disabled="
            !point || Boolean(data.evacuation.ended_at) || Boolean(row.left_at) || busy === row.check_in_id
          "
          @click="toggle(row)"
        >
          <span class="roll-call__name">{{ row.visitor }}</span>
          <!-- Un groupe marqué en sécurité d'un toucher compte pour ses participants (audit neutre du 26/11). -->
          <span v-if="row.people > 1" class="tag" data-testid="group-size">{{
            t("app.visits.participants", { count: row.people }, row.people)
          }}</span>
          <span class="muted">{{
            [row.employee ? t("app.emergency.employee") : row.company, row.tenant].filter(Boolean).join(" — ")
          }}</span>
          <span v-if="row.badge_number" class="tag" data-testid="roll-call-badge-number">{{
            t("app.badges.number_tag", { number: row.badge_number })
          }}</span>
          <span v-if="row.mark" class="tag">{{
            t("app.emergency.safe_at", { point: row.mark.point_name ?? row.mark.point })
          }}</span>
          <span v-else-if="row.left_at" class="tag">{{ t("app.roll_call.left") }}</span>
          <span v-else class="tag error">{{ t("app.emergency.not_found") }}</span>
        </button>
        <ActionFeedback :feedback="fb" :at="`row:${row.check_in_id}`" />
      </li>
    </ul>
  </section>
</template>
