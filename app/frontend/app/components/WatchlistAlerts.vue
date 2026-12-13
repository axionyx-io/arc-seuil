<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { formatInZone, formatInAppZone } from "@/lib/datetime";
import { api, ApiError, errorMessage } from "@/lib/api";
import { live, type LiveHandle } from "@/lib/cable";
import { useSessionStore } from "@/app/stores/session";
import type { WatchlistAlertRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Alertes de la liste de surveillance (SEC-02) : en direct (signal sans contenu), le résumé sans nom sert au
// rafraîchissement ; la liste nominative n'est relue (et journalisée côté serveur) que lorsque le résumé change.
const { t, locale } = useI18n();
const session = useSessionStore();
const alerts = ref<WatchlistAlertRow[]>([]);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais « Aucune alerte » ;
// le résumé est oublié pour que la liste soit relue au prochain signal (avant : plus jamais relue).
const loadError = ref<unknown>(null);
const notice = ref<string | null>(null);
let last = "";
let handle: LiveHandle | null = null;
async function loadList() {
  try {
    alerts.value = (await api<{ alerts: WatchlistAlertRow[] }>("/app/watchlist_alerts")).alerts;
    loadError.value = null;
  } catch (e) {
    last = "";
    loadError.value = e;
  }
}
async function refresh() {
  try {
    const summary = await api<{ open: number; latest: string | null }>("/app/watchlist_alerts?summary=1");
    const key = `${summary.open}|${summary.latest}`;
    if (key !== last) {
      last = key;
      await loadList();
    } else loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
async function decide(alert: WatchlistAlertRow, action: "clear" | "confirm") {
  notice.value = null;
  error.value = null;
  try {
    await api(`/app/watchlist_alerts/${alert.public_id}/${action}`, { method: "POST" });
    notice.value = t(
      action === "clear" ? "app.watchlist.alerts.cleared_notice" : "app.watchlist.alerts.confirmed_notice",
    );
    await refresh();
  } catch (e) {
    // Alerte déjà traitée par quelqu'un d'autre (409) : une information, la liste relue montre son état
    //.
    if (e instanceof ApiError && e.status === 409) {
      notice.value = t("app.watchlist.alerts.already_handled");
      last = "";
      await refresh();
    } else error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
// Heures d'une alerte dans le fuseau du SITE de la visite (convention du lot 1) ; sans visite, celui du navigateur.
function when(iso: string | null, timeZone?: string) {
  if (!iso) return "";
  return timeZone
    ? formatInZone(iso, locale.value, timeZone)
    : formatInAppZone(iso, locale.value, { dateStyle: "short", timeStyle: "short" });
}
onMounted(() => {
  handle = live(
    { channel: "WatchlistChannel", tenant: session.context?.tenant.public_id ?? "" },
    () => void refresh(),
  );
  void refresh();
});
onBeforeUnmount(() => handle?.stop());
</script>
<template>
  <section class="panel" data-testid="watchlist-alerts">
    <h3>{{ t("app.watchlist.alerts.title") }}</h3>
    <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="refresh" />
    <p v-if="notice" role="status" class="flash flash--notice">{{ notice }}</p>
    <p v-if="alerts.length === 0 && !loadError" class="muted">{{ t("app.watchlist.alerts.none") }}</p>
    <ul v-else class="plain">
      <li
        v-for="alert in alerts"
        :key="alert.public_id"
        :class="['panel', alert.state === 'open' ? 'panel--alert' : '']"
        :data-alert-state="alert.state"
      >
        <p>
          <span :class="['tag', alert.kind === 'banned' ? 'tag--danger' : '']">{{
            t(`app.watchlist.kinds.${alert.kind}`)
          }}</span>
          <strong>{{ alert.visitor?.name ?? "—" }}</strong>
          <span v-if="alert.visitor?.company" class="muted"> ({{ alert.visitor.company }})</span>
          · {{ t(`app.watchlist.alerts.trigger.${alert.trigger}`) }} ·
          {{ when(alert.created_at, alert.visit?.time_zone) }}
        </p>
        <p class="small">
          {{
            t(`app.watchlist.alerts.match.${alert.match}`, {
              entry:
                alert.entry?.name ??
                (alert.shared_from
                  ? t("app.watchlist.alerts.shared_entry", { tenant: alert.shared_from })
                  : t("app.watchlist.alerts.deleted_entry")),
              score: Math.round(alert.score * 100),
            })
          }}
          <span v-if="alert.entry?.reason"> — {{ alert.entry.reason }}</span>
        </p>
        <p v-if="alert.matched_on" class="small muted" data-testid="alert-matched-on">
          {{
            alert.matched_on === "declared" && alert.declared_company
              ? t("app.watchlist.alerts.matched_on.declared_company", { company: alert.declared_company })
              : t(`app.watchlist.alerts.matched_on.${alert.matched_on}`)
          }}
        </p>
        <p v-if="alert.visit" class="small muted">
          {{ t("app.watchlist.alerts.visit", { site: alert.visit.site, host: alert.visit.host ?? "—" }) }}
          <template v-if="alert.arrived_at">
            ·
            {{
              t("app.watchlist.alerts.arrived", { time: when(alert.arrived_at, alert.visit?.time_zone) })
            }}</template
          >
          <template v-if="alert.left_at">
            ·
            {{
              t("app.watchlist.alerts.left", { time: when(alert.left_at, alert.visit?.time_zone) })
            }}</template
          >
        </p>
        <div v-if="alert.state === 'open'" class="actions">
          <button
            type="button"
            class="button button--small"
            data-action="clear"
            @click="decide(alert, 'clear')"
          >
            {{ t("app.watchlist.alerts.clear") }}
          </button>
          <button
            type="button"
            class="button button--small button--danger"
            data-action="confirm"
            @click="decide(alert, 'confirm')"
          >
            {{ t("app.watchlist.alerts.confirm") }}
          </button>
        </div>
        <p v-else class="small muted">
          {{
            t(`app.watchlist.alerts.states.${alert.state}`, {
              who: alert.handled_by ?? "—",
              time: when(alert.handled_at, alert.visit?.time_zone),
            })
          }}
        </p>
      </li>
    </ul>
  </section>
</template>
