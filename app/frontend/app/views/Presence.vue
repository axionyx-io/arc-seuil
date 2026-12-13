<script setup lang="ts">
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import StaleNotice from "@/app/components/StaleNotice.vue";
import { computed, onBeforeUnmount, onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { live, type LiveHandle } from "@/lib/cable";
import { formatTimeInZone } from "@/lib/datetime";
import { useSessionStore } from "@/app/stores/session";
import type { BadgeNumberFeedback, PresenceData, PresenceRow, WifiDisplay } from "@/app/types";
import FocusPanel from "@/app/components/FocusPanel.vue";
import LoadFailed from "@/components/LoadFailed.vue";
import ActionFeedback from "@/components/ActionFeedback.vue";
import BadgeNumberField from "@/app/components/BadgeNumberField.vue";
import { useActionFeedback } from "@/lib/action_feedback";
// « Qui est sur site » (REC-02) : passages ouverts du site, mis à jour sans recharger (signal Action Cable, repli 5 s),
// filtrables par entité ; la réception enregistre un départ d'un toucher (REC-04).
const { t, locale } = useI18n();
const session = useSessionStore();
const desk = session.can("badges.manage");
const exportable = session.can("export.presence") || session.can("export.all");
// V2-13 : réglage « Badges » de l'entité, lu avec la liste. « number » : numéro saisi par l'accueil, aucun écran Exos ;
// « none » : pas de colonne Badge ; « exos » : badge du contrôle d'accès (comportement d'avant).
const badgeMode = computed(() => data.value?.badge_mode ?? "exos");
// Décision d'Axionyx du 03/12 00h47 : un champ que l'accueil doit remplir ne reste pas caché sous la colonne d'actions
// collante. Site d'une seule entité : pas de colonne « Entité ». Site partagé : jusqu'à 1024 px, le « Badge n° » de la
// réception passe dans la colonne d'actions (backoffice.css, .badge-slot--*).
const sharedSite = computed(() => data.value?.site?.shared ?? true);
const movableBadge = computed(() => desk && sharedSite.value && badgeMode.value === "number");
// Saisie en cours par passage, partagée par les deux champs d'une ligne (contrôle de code c10) ; retour de la dernière
// saisie AU-DESSUS du tableau, jamais dans une cellule (geste réel du 03/12, défaut 00h18).
const badgeDrafts = reactive<Record<string, string>>({});
const badgeFeedback = ref<BadgeNumberFeedback | null>(null);
function badgeDraft(row: PresenceRow) {
  return badgeDrafts[row.check_in_id ?? ""] ?? row.badge_number ?? "";
}
function onBadgeSaved(row: PresenceRow) {
  delete badgeDrafts[row.check_in_id ?? ""];
  void load();
}
function exportUrl(format: "pdf" | "csv") {
  const query = new URLSearchParams();
  for (const [key, value] of Object.entries(filters)) if (value) query.set(key, value);
  return `/app/presence.${format}?${query.toString()}`;
}
const filters = reactive({ site: "", tenant: "" });
const data = ref<PresenceData | null>(null);
const notice = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer » ; la dernière liste reçue reste
// affichée sous l'alerte (rafraîchissement en direct), jamais « Personne sur site » à la place.
const loadError = ref<unknown>(null);
// Dernière lecture réussie (heure du serveur et heure de réception) : après un échec, la liste gardée dit de quand elle
// date.
const lastRead = ref<{ at: string; receivedAt: number } | null>(null);
const stale = computed(() => !!loadError.value && !!lastRead.value && !!data.value?.rows.length);
const connected = ref(false);
let handle: LiveHandle | null = null;
async function load() {
  const query = new URLSearchParams();
  for (const [key, value] of Object.entries(filters)) if (value) query.set(key, value);
  try {
    data.value = await api<PresenceData>(`/app/presence?${query.toString()}`);
    lastRead.value = { at: data.value.generated_at ?? new Date().toISOString(), receivedAt: Date.now() };
    loadError.value = null;
    if (data.value.site && data.value.site.public_id !== filters.site) {
      filters.site = data.value.site.public_id;
      subscribe();
    }
  } catch (e) {
    loadError.value = e;
  }
}
function subscribe() {
  handle?.stop();
  handle = filters.site
    ? live({ channel: "PresenceChannel", site: filters.site }, () => void load(), {
        onStatus: (value) => (connected.value = value),
      })
    : null;
}
function changeSite() {
  filters.tenant = "";
  subscribe();
  void load();
}
// Retour de chaque action de la ligne à côté de ses boutons (« Émettre un badge » muet).
const fb = useActionFeedback();
async function badge(row: PresenceRow, method: "POST" | "DELETE") {
  const done = await fb.attempt(
    `row:${row.check_in_id}`,
    () => api(`/app/check_ins/${row.check_in_id}/badge`, { method }),
    t(method === "POST" ? "app.feedback.badge_requested" : "app.feedback.badge_revoke_requested", {
      name: row.visitor,
    }),
  );
  if (done) await load();
}
function badgeLabel(row: PresenceRow) {
  // Aucune cellule vide (refonte visuelle du 27/11) : « Aucun badge » dit que rien n'a été émis.
  if (!row.badge) return t("app.badges.none");
  if (row.badge.cancelled) return t("app.badges.cancelled");
  const state = t(`app.badges.states.${row.badge.state}`);
  if (row.badge.mode === "simulated") return `${state} (${t("app.badges.simulated")})`;
  if (row.badge.mode === "unverified") return `${state} (${t("app.badges.unverified")})`;
  return state;
}
const wifi = ref<(WifiDisplay & { visitor: string }) | null>(null);
async function showWifi(row: PresenceRow) {
  try {
    wifi.value = {
      ...(await api<WifiDisplay>(`/app/check_ins/${row.check_in_id}/wifi`)),
      visitor: row.visitor,
    };
  } catch (e) {
    fb.fail(`row:${row.check_in_id}`, e);
  }
}
async function depart(row: PresenceRow) {
  if (!window.confirm(t("app.desk.depart_confirm", { name: row.visitor }))) return;
  notice.value = null;
  // La ligne disparaît au départ : le message reste en tête de liste (notice) ; un échec reste sur la ligne.
  const done = await fb.attempt(
    `row:${row.check_in_id}`,
    () => api(`/app/check_ins/${row.check_in_id}/departure`, { method: "POST" }),
    null,
  );
  if (done) {
    // V2-13 : au départ, rappel du badge numéroté à récupérer (mode « numéro »).
    notice.value = [
      t("app.desk.left", { name: row.visitor }),
      row.badge_number ? t("app.badges.number_return", { number: row.badge_number }) : "",
    ]
      .filter(Boolean)
      .join(" ");
    await load();
  }
}
function time(iso: string) {
  return data.value?.site ? formatTimeInZone(iso, locale.value, data.value.site.time_zone) : "";
}
onMounted(load);
onBeforeUnmount(() => handle?.stop());
</script>
<template>
  <section class="panel" data-testid="presence">
    <div class="panel__head">
      <h1>{{ t("app.presence.title") }}</h1>
      <!-- Jamais « en direct » sur une liste dont la relecture échoue (WebSocket ouvert mais lecture HTTP perdue). -->
      <p v-if="data" class="tag" data-testid="presence-count" :data-live="connected && !stale">
        {{ t("app.presence.count", { count: data.total ?? 0 }) }} ·
        {{
          stale ? t("app.live.not_current") : connected ? t("app.presence.live") : t("app.presence.polling")
        }}
      </p>
    </div>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <p v-if="notice" role="status" class="flash flash--notice">{{ notice }}</p>
    <p
      v-for="kiosk in data?.kiosks_offline ?? []"
      :key="kiosk.name"
      role="alert"
      class="flash flash--alert"
      data-testid="kiosk-offline"
    >
      {{ t("app.kiosk_offline_alert", { name: kiosk.name, time: time(kiosk.since) }) }}
    </p>
    <p v-if="data?.badge_alerts" role="alert" class="flash flash--warning" data-testid="badge-alerts">
      {{ t("app.badges.alerts_banner", { count: data.badge_alerts }) }}
    </p>
    <form v-if="data" class="filters" @submit.prevent>
      <label>
        {{ t("app.visits.site") }}
        <select v-model="filters.site" name="site" @change="changeSite">
          <option v-for="site in data.sites" :key="site.public_id" :value="site.public_id">
            {{ site.name }}
          </option>
        </select>
      </label>
      <label v-if="(data.tenants?.length ?? 0) > 1 || filters.tenant">
        {{ t("app.registry.tenant") }}
        <select v-model="filters.tenant" name="tenant" @change="load">
          <option value="">{{ t("app.registry.all") }}</option>
          <option v-for="name in data.tenants" :key="name" :value="name">{{ name }}</option>
        </select>
      </label>
      <p v-if="exportable" class="actions" data-testid="presence-export">
        <a class="button button--small" :href="exportUrl('pdf')" download>{{ t("app.presence.pdf") }}</a>
        <a class="button button--small" :href="exportUrl('csv')" download>{{ t("app.presence.csv") }}</a>
      </p>
    </form>
    <FocusPanel
      v-if="wifi"
      :title="t('app.presence.wifi_for', { name: wifi.visitor })"
      testid="wifi-display"
      @cancel="wifi = null"
    >
      <img :src="wifi.qr" :alt="t('app.presence.wifi')" width="200" height="200" />
      <p>
        {{
          wifi.auth === "voucher"
            ? t("app.presence.wifi_voucher", { ssid: wifi.ssid, code: wifi.password })
            : t("app.presence.wifi_credentials", { ssid: wifi.ssid, password: wifi.password })
        }}
      </p>
      <button type="button" class="link" @click="wifi = null">{{ t("app.desk.cancel") }}</button>
    </FocusPanel>
    <div v-if="badgeMode === 'number' && desk" aria-live="polite" data-testid="presence-badge-status">
      <p
        v-if="badgeFeedback"
        :role="badgeFeedback.kind === 'ok' ? 'status' : 'alert'"
        :class="badgeFeedback.kind === 'ok' ? 'flash flash--notice' : 'flash flash--alert'"
      >
        {{ badgeFeedback.text }}
      </p>
      <p
        v-if="badgeFeedback?.duplicate"
        role="alert"
        class="flash flash--warning"
        data-testid="badge-number-duplicate"
      >
        {{ badgeFeedback.duplicate }}
      </p>
    </div>
    <p v-if="data && !loadError && data.rows.length === 0" class="muted">{{ t("app.presence.none") }}</p>
    <StaleNotice
      v-if="stale && lastRead && data?.site"
      id="presence-stale"
      :at="lastRead.at"
      :received-at="lastRead.receivedAt"
      :time-zone="data.site.time_zone"
    />
    <ScrollRegion
      v-if="data && data.rows.length"
      :label="t('app.presence.title')"
      :class="{ 'live-stale': stale }"
      :aria-describedby="stale ? 'presence-stale' : undefined"
    >
      <table
        class="table"
        :class="{ 'presence-table--movable-badge': movableBadge }"
        data-testid="presence-rows"
      >
        <thead>
          <tr>
            <th>{{ t("app.visits.visitors") }}</th>
            <th>{{ t("app.visits.host") }}</th>
            <th v-if="sharedSite">{{ t("app.registry.tenant") }}</th>
            <th>{{ t("app.registry.arrived") }}</th>
            <th v-if="badgeMode !== 'none'" class="badge-slot--column">{{ t("app.badges.title") }}</th>
            <th v-if="desk">
              <span class="visually-hidden">{{ t("app.desk.actions") }}</span>
            </th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="(row, index) in data.rows" :key="index" :data-tenant="row.tenant">
            <td>
              {{ row.visitor }}<span v-if="row.company" class="muted"> ({{ row.company }})</span>
              <span v-if="row.people > 1" class="tag">{{
                t("app.visits.participants", { count: row.people }, row.people)
              }}</span>
            </td>
            <td>{{ row.host }}</td>
            <td v-if="sharedSite">{{ row.tenant }}</td>
            <td>{{ time(row.arrived_at) }}</td>
            <td
              v-if="badgeMode === 'number'"
              class="badge-slot--column"
              data-testid="badge-number"
              :data-number="row.badge_number ?? ''"
            >
              <BadgeNumberField
                v-if="desk && row.check_in_id"
                :check-in-id="row.check_in_id"
                :number="row.badge_number ?? null"
                :name="row.visitor"
                compact
                :draft="badgeDraft(row)"
                @update:draft="(v: string) => (badgeDrafts[row.check_in_id ?? ''] = v)"
                @feedback="(f: BadgeNumberFeedback) => (badgeFeedback = f)"
                @saved="onBadgeSaved(row)"
              />
              <span v-else-if="row.badge_number">{{
                t("app.badges.number_tag", { number: row.badge_number })
              }}</span>
              <span v-else class="muted">{{ t("app.badges.none") }}</span>
              <span v-if="row.badge_duplicate" class="tag tag--danger" data-testid="badge-duplicate">{{
                t("app.badges.duplicate_tag")
              }}</span>
              <!-- Badge Exos déjà émis avant le passage au numéro, peut-être encore actif : montré, désactivable. -->
              <span v-if="row.badge" class="tag" data-testid="badge-state" :data-state="row.badge.state">{{
                badgeLabel(row)
              }}</span>
            </td>
            <td
              v-else-if="badgeMode === 'exos'"
              data-testid="badge-state"
              :data-state="row.badge?.state ?? 'none'"
            >
              <span :class="{ error: row.badge?.alert || row.badge?.state === 'failed' }">{{
                badgeLabel(row)
              }}</span>
              <span v-if="row.badge?.alert" class="tag">{{ t("app.badges.alert") }}</span>
            </td>
            <td v-if="desk">
              <!-- Site partagé, jusqu'à 1024 px : le numéro se saisit ici, dans la colonne collante. -->
              <div v-if="movableBadge && row.check_in_id" class="badge-slot--actions">
                <BadgeNumberField
                  :check-in-id="row.check_in_id"
                  :number="row.badge_number ?? null"
                  :name="row.visitor"
                  compact
                  :draft="badgeDraft(row)"
                  @update:draft="(v: string) => (badgeDrafts[row.check_in_id ?? ''] = v)"
                  @feedback="(f: BadgeNumberFeedback) => (badgeFeedback = f)"
                  @saved="onBadgeSaved(row)"
                />
                <span v-if="row.badge_duplicate" class="tag tag--danger">{{
                  t("app.badges.duplicate_tag")
                }}</span>
              </div>
              <button
                v-if="
                  badgeMode === 'exos' &&
                  row.check_in_id &&
                  (!row.badge || row.badge.state === 'deactivated' || row.badge.state === 'failed')
                "
                type="button"
                class="button button--small"
                data-action="badge"
                @click="badge(row, 'POST')"
              >
                {{ row.badge?.state === "failed" ? t("app.badges.retry") : t("app.badges.issue") }}
              </button>
              <button
                v-if="row.check_in_id && row.badge?.state === 'issued'"
                type="button"
                class="button button--small"
                data-action="revoke-badge"
                @click="badge(row, 'DELETE')"
              >
                {{ t("app.badges.revoke") }}
              </button>
              <button
                v-if="row.check_in_id && row.wifi?.displayable"
                type="button"
                class="button button--small"
                data-action="wifi"
                @click="showWifi(row)"
              >
                {{ t("app.presence.wifi") }}
              </button>
              <a
                v-if="row.check_in_id"
                class="button button--small"
                :href="`/app/check_ins/${row.check_in_id}/label`"
                target="_blank"
                rel="noopener"
                data-action="label"
                >{{ t("app.presence.label") }}</a
              >
              <button
                v-if="row.check_in_id"
                type="button"
                class="button button--small"
                data-action="depart"
                @click="depart(row)"
              >
                {{ t("app.desk.depart") }}
              </button>
              <ActionFeedback :feedback="fb" :at="`row:${row.check_in_id}`" />
            </td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
  </section>
</template>
