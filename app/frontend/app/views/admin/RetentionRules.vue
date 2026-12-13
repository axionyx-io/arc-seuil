<script setup lang="ts">
import { formatInAppZone } from "@/lib/datetime";
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import { onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import type { RetentionState } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Conservation des données de l'entité (ADM-12, RGPD-01) : une durée par type, dans ses bornes ; ce que fait la règle
// (purge, revue, conservation sans purge pour les tables en ajout seul) ; aperçu de la prochaine purge ; purge
// immédiate en tâche de fond. La purge quotidienne tourne seule (RGPD-02).
const { t, locale } = useI18n();
const state = ref<RetentionState | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
// Retour à côté du bouton : durée enregistrée sur sa ligne, purge sous son bouton.
const fb = useActionFeedback();
// Retour visible de « Purger maintenant » (audit de recette du 17/11) : tant que la purge demandée n'a
// pas tourné, l'écran le dit et relit l'état et l'aperçu toutes les 3 s (2 min au plus) ; à la fin, il l'annonce.
const POLL_MS = 3000;
const POLL_MAX = 40;
let timer: ReturnType<typeof setTimeout> | null = null;
let polls = 0;
async function load() {
  try {
    const wasPending = state.value?.purge_pending === true;
    state.value = await api<RetentionState>("/app/admin/retention_rules");
    if (wasPending && !state.value.purge_pending && !state.value.purge_stalled)
      fb.ok("purge", t("app.retention.done"));
    if (state.value.purge_pending && polls < POLL_MAX) {
      polls += 1;
      timer = setTimeout(() => void load(), POLL_MS);
    }
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
onBeforeUnmount(() => {
  if (timer) clearTimeout(timer);
});
async function save(rule: { data_type: string; days: number }) {
  const done = await fb.attempt(
    `rule:${rule.data_type}`,
    () =>
      api(`/app/admin/retention_rules/${rule.data_type}`, {
        method: "PATCH",
        body: JSON.stringify({ retention_rule: { days: rule.days } }),
      }),
    t("app.saved"),
  );
  if (done) await load();
}
async function purge() {
  if (!window.confirm(t("app.retention.confirm_purge"))) return;
  fb.clear();
  try {
    await api("/app/admin/retention_rules/purge", { method: "POST" });
    polls = 0;
    await load();
  } catch (e) {
    fb.fail("purge", e);
  }
}
function when(iso: string | null) {
  return iso ? formatInAppZone(iso, locale.value, { dateStyle: "medium", timeStyle: "short" }) : "—";
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="retention">
    <h1>{{ t("app.retention.title") }}</h1>
    <p class="muted">{{ t("app.retention.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <ScrollRegion v-if="state" :label="t('app.retention.title')">
      <table class="table" data-testid="retention-rules">
        <thead>
          <tr>
            <th>{{ t("app.retention.data_type") }}</th>
            <th>{{ t("app.retention.days") }}</th>
            <th>{{ t("app.retention.effect") }}</th>
            <th>{{ t("app.retention.last_purge") }}</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="rule in state.rules" :key="rule.data_type" :data-rule="rule.data_type">
            <td>{{ t(`app.retention.types.${rule.data_type}`) }}</td>
            <td>
              <form class="inline" @submit.prevent="save(rule)">
                <input
                  v-model.number="rule.days"
                  type="number"
                  :min="rule.min"
                  :max="rule.max"
                  :name="`days_${rule.data_type}`"
                  :aria-label="
                    t('app.retention.days_for', { type: t(`app.retention.types.${rule.data_type}`) })
                  "
                />
                <button type="submit" class="button button--small">{{ t("app.save") }}</button>
                <ActionFeedback :feedback="fb" :at="`rule:${rule.data_type}`" />
              </form>
              <span class="muted small">{{
                t("app.retention.bounds", { min: rule.min, max: rule.max })
              }}</span>
            </td>
            <td>{{ t(`app.retention.effects.${rule.effect}`) }}</td>
            <td>{{ when(rule.last_purge_at) }}</td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
    <section v-if="state" class="panel" data-testid="retention-preview">
      <h3>{{ t("app.retention.preview") }}</h3>
      <ul class="plain">
        <li>{{ t("app.retention.preview_visits_deleted", { count: state.preview.visits_deleted }) }}</li>
        <li>
          {{ t("app.retention.preview_visits_anonymized", { count: state.preview.visits_anonymized }) }}
        </li>
        <li>{{ t("app.retention.preview_visitors", { count: state.preview.visitors }) }}</li>
        <li>{{ t("app.retention.preview_photos", { count: state.preview.photos }) }}</li>
        <li>
          {{ t("app.retention.preview_signature_images", { count: state.preview.signature_images }) }}
        </li>
        <li>{{ t("app.retention.preview_parcels", { count: state.preview.parcels ?? 0 }) }}</li>
        <li>
          {{
            t("app.retention.preview_employee_presences", { count: state.preview.employee_presences ?? 0 })
          }}
        </li>
        <li>
          {{
            t("app.retention.preview_webhook_deliveries", { count: state.preview.webhook_deliveries ?? 0 })
          }}
        </li>
      </ul>
      <p class="muted">{{ t("app.retention.append_only") }}</p>
      <p v-if="state.purge_pending" role="status" class="flash flash--notice" data-testid="purge-running">
        {{ t("app.retention.running", { time: when(state.purge_requested_at) }) }}
      </p>
      <p
        v-else-if="state.purge_stalled"
        role="alert"
        class="flash flash--warning"
        data-testid="purge-stalled"
      >
        {{ t("app.retention.stalled", { time: when(state.purge_requested_at) }) }}
      </p>
      <button type="button" class="button button--danger" :disabled="state.purge_pending" @click="purge">
        {{ t("app.retention.purge_now") }}
      </button>
      <ActionFeedback :feedback="fb" at="purge" />
    </section>
  </section>
</template>
