<script setup lang="ts">
import { formatInAppZone } from "@/lib/datetime";
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, ApiError, errorMessage } from "@/lib/api";
import type { DirectorySyncState } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Synchronisation de l'annuaire (INT-01) : dernière passe (compteurs seulement), passe à la demande, et
// passe « forcée » quand le garde-fou des 20 % l'a arrêtée, après vérification par l'administrateur.
const { t, locale } = useI18n();
const state = ref<DirectorySyncState | null>(null);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const notice = ref<string | null>(null);
// Demande refusée parce qu'une autre a été faite il y a moins de 5 min (429) : une INFORMATION, pas une erreur
// (ordre d'Axionyx du 28/11 : bandeau rouge pour un annuaire à jour) ; heure de la demande et heure à
// partir de laquelle une nouvelle demande est possible.
const throttled = ref<{ at: string; next: string } | null>(null);
// « Forcer » : seulement si le serveur dit que l'utilisateur couvre les entités touchées par l'arrêt (G5, PC1).
const canForce = computed(() => state.value?.can_force === true);
// Retour visible (audit de recette du 17/11) : tant que la passe demandée n'est pas faite, l'écran le
// dit et relit l'état toutes les 3 s (2 min au plus) ; à la fin, il l'annonce avec les compteurs.
const POLL_MS = 3000;
const POLL_MAX = 40;
let timer: ReturnType<typeof setTimeout> | null = null;
let polls = 0;
async function load() {
  try {
    const wasPending = state.value?.pending === true;
    state.value = await api<DirectorySyncState>("/app/admin/directory_sync");
    if (wasPending && !state.value.pending)
      notice.value = state.value.stalled ? null : t("app.directory.done");
    if (state.value.pending && polls < POLL_MAX) {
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
async function request(force: boolean) {
  error.value = null;
  notice.value = null;
  throttled.value = null;
  try {
    await api("/app/admin/directory_sync", { method: "POST", body: JSON.stringify({ force }) });
    polls = 0;
    await load();
  } catch (e) {
    if (e instanceof ApiError && e.status === 429) {
      const at = state.value?.requested_at ?? state.value?.last_run?.occurred_at ?? new Date().toISOString();
      const next = new Date(Date.parse(at) + (state.value?.throttle_seconds ?? 300) * 1000).toISOString();
      throttled.value = { at, next };
    } else error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
function when(iso: string) {
  return formatInAppZone(iso, locale.value, {
    dateStyle: "medium",
    timeStyle: "short",
  });
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="directory-sync">
    <h1>{{ t("app.directory.title") }}</h1>
    <p class="muted">{{ t("app.directory.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <template v-if="state">
      <p v-if="!state.last_run" class="muted">{{ t("app.directory.never") }}</p>
      <template v-else-if="state.last_run.action === 'directory.synced'">
        <p data-testid="directory-last">
          {{ t("app.directory.last_synced", { time: when(state.last_run.occurred_at) }) }}
        </p>
        <ul class="tags">
          <li
            v-for="key in ['seen', 'created', 'updated', 'reactivated', 'deactivated']"
            :key="key"
            class="tag"
          >
            {{
              t(
                `app.directory.counts.${key}`,
                { count: state.last_run.data[key] ?? 0 },
                Number(state.last_run.data[key] ?? 0),
              )
            }}
          </li>
        </ul>
      </template>
      <p v-else role="alert" class="flash flash--alert" data-testid="directory-aborted">
        {{
          t(
            `app.directory.aborted.${state.last_run.data.reason}`,
            {
              time: when(state.last_run.occurred_at),
              count: state.last_run.data.deactivations ?? 0,
              active: state.last_run.data.active ?? 0,
            },
            Number(state.last_run.data.deactivations ?? 0),
          )
        }}
      </p>
      <div class="actions">
        <button type="button" class="button" :disabled="state.pending" @click="request(false)">
          {{ t("app.directory.sync_now") }}
        </button>
        <button v-if="canForce" type="button" class="button button--danger" @click="request(true)">
          {{ t("app.directory.force") }}
        </button>
      </div>
      <!-- Refus d'une demande à côté des boutons. -->
      <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
      <p v-if="state.pending" role="status" class="flash flash--notice" data-testid="directory-running">
        {{ t("app.directory.running", { time: when(state.requested_at ?? "") }) }}
      </p>
      <p v-else-if="state.stalled" role="alert" class="flash flash--warning" data-testid="directory-stalled">
        {{ t("app.directory.stalled", { time: when(state.requested_at ?? "") }) }}
      </p>
      <p v-if="notice" role="status" class="flash flash--notice">{{ notice }}</p>
      <p v-if="throttled" role="status" class="flash flash--notice" data-testid="directory-throttled">
        {{
          t("app.directory.throttled", {
            time: when(throttled.at),
            next: formatInAppZone(throttled.next, locale, { timeStyle: "short" }),
          })
        }}
      </p>
    </template>
  </section>
</template>
