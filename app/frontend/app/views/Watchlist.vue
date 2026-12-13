<script setup lang="ts">
import { formatInAppZone } from "@/lib/datetime";
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import { computed, onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import WatchlistAlerts from "@/app/components/WatchlistAlerts.vue";
import type { WatchlistData, WatchlistEntryRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Liste de surveillance de l'entité (SEC-01, SEC-03) : administrateur et sécurité seulement ; chaque ouverture de la
// liste est journalisée par le serveur. Aucun export. Revue annuelle des entrées.
const { t, locale } = useI18n();
const data = ref<WatchlistData | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
// Retour à côté du bouton ; une entrée retirée quitte la liste, son retour s'affiche en tête.
const fb = useActionFeedback();
const search = ref("");
const editing = ref<string | null>(null);
const draft = reactive({ first_name: "", last_name: "", company: "", kind: "banned", reason: "" });
const entries = computed(() => {
  const needle = search.value.trim().toLowerCase();
  return (data.value?.entries ?? []).filter(
    (e) =>
      !needle || `${e.first_name ?? ""} ${e.last_name} ${e.company ?? ""}`.toLowerCase().includes(needle),
  );
});
async function call(key: string, path: string, init: Parameters<typeof api>[1], done: string, failKey = key) {
  fb.clear();
  try {
    await api(path, init);
    fb.ok(key, t(done));
    await load();
    return true;
  } catch (e) {
    fb.fail(failKey, e);
    return false;
  }
}
async function load() {
  try {
    data.value = await api<WatchlistData>("/app/watchlist");
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
function edit(entry: WatchlistEntryRow | null) {
  editing.value = entry?.public_id ?? null;
  Object.assign(draft, {
    first_name: entry?.first_name ?? "",
    last_name: entry?.last_name ?? "",
    company: entry?.company ?? "",
    kind: entry?.kind ?? "banned",
    reason: entry?.reason ?? "",
  });
}
async function save() {
  const body = JSON.stringify({ watchlist_entry: { ...draft } });
  const ok = editing.value
    ? await call("form", `/app/watchlist/${editing.value}`, { method: "PATCH", body }, "app.watchlist.saved")
    : await call("form", "/app/watchlist", { method: "POST", body }, "app.watchlist.saved");
  if (ok) edit(null);
}
function remove(entry: WatchlistEntryRow) {
  if (window.confirm(t("app.watchlist.confirm_delete")))
    void call(
      "list",
      `/app/watchlist/${entry.public_id}`,
      { method: "DELETE" },
      "app.watchlist.deleted",
      `row:${entry.public_id}`,
    );
}
function review(entry: WatchlistEntryRow) {
  void call(
    `row:${entry.public_id}`,
    `/app/watchlist/${entry.public_id}/review`,
    { method: "POST" },
    "app.watchlist.review_done",
  );
}
function day(iso: string | null) {
  return iso ? formatInAppZone(iso, locale.value, { dateStyle: "medium" }) : "—";
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="watchlist">
    <h1>{{ t("app.watchlist.title") }}</h1>
    <p class="muted">{{ t("app.watchlist.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <WatchlistAlerts />
    <p v-if="data?.due" role="alert" class="flash flash--warning" data-testid="watchlist-due">
      {{ t("app.watchlist.due_banner", { count: data.due }) }}
    </p>
    <form v-if="data" class="panel" data-testid="watchlist-form" @submit.prevent="save">
      <h3>{{ editing ? t("app.watchlist.edit") : t("app.watchlist.new") }}</h3>
      <div class="filters">
        <label>
          {{ t("app.watchlist.first_name") }}
          <input v-model="draft.first_name" name="first_name" autocomplete="off" />
        </label>
        <label>
          {{ t("app.watchlist.last_name") }}
          <input v-model="draft.last_name" name="last_name" required autocomplete="off" />
        </label>
        <label>
          {{ t("app.watchlist.company") }}
          <input v-model="draft.company" name="company" autocomplete="off" />
        </label>
        <label>
          {{ t("app.watchlist.kind") }}
          <select v-model="draft.kind" name="kind">
            <option v-for="kind in data.kinds" :key="kind" :value="kind">
              {{ t(`app.watchlist.kinds.${kind}`) }}
            </option>
          </select>
        </label>
      </div>
      <label>
        {{ t("app.watchlist.reason") }}
        <textarea v-model="draft.reason" name="reason" rows="2" maxlength="1000"></textarea>
      </label>
      <div class="actions">
        <button type="submit" class="button">{{ t("app.save") }}</button>
        <button v-if="editing" type="button" class="link" @click="edit(null)">
          {{ t("app.desk.cancel") }}
        </button>
        <ActionFeedback :feedback="fb" at="form" />
      </div>
    </form>
    <ActionFeedback :feedback="fb" at="list" />
    <label v-if="data && data.entries.length" class="filters">
      {{ t("app.watchlist.search") }}
      <input v-model="search" name="watchlist_search" type="search" autocomplete="off" />
    </label>
    <p v-if="data && data.entries.length === 0" class="muted">{{ t("app.watchlist.none") }}</p>
    <ScrollRegion v-if="entries.length" :label="t('app.watchlist.title')">
      <table class="table" data-testid="watchlist-rows">
        <thead>
          <tr>
            <th>{{ t("app.watchlist.person") }}</th>
            <th>{{ t("app.watchlist.kind") }}</th>
            <th>{{ t("app.watchlist.reason") }}</th>
            <th>{{ t("app.watchlist.reviewed") }}</th>
            <th>
              <span class="visually-hidden">{{ t("app.desk.actions") }}</span>
            </th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="entry in entries" :key="entry.public_id" :data-entry="entry.last_name">
            <td>
              {{ entry.first_name }} {{ entry.last_name }}
              <span v-if="entry.company" class="muted">({{ entry.company }})</span>
            </td>
            <td>
              <span :class="['tag', entry.kind === 'banned' ? 'tag--danger' : '']">{{
                t(`app.watchlist.kinds.${entry.kind}`)
              }}</span>
            </td>
            <td>{{ entry.reason }}</td>
            <td>
              {{ day(entry.reviewed_at) }}
              <span v-if="entry.due" class="tag tag--danger">{{ t("app.watchlist.due") }}</span>
            </td>
            <td>
              <button type="button" class="link" @click="edit(entry)">{{ t("app.roles.edit") }}</button>
              <button v-if="entry.due" type="button" class="link" @click="review(entry)">
                {{ t("app.watchlist.review") }}
              </button>
              <button type="button" class="link" @click="remove(entry)">{{ t("app.remove") }}</button>
              <ActionFeedback :feedback="fb" :at="`row:${entry.public_id}`" />
            </td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
  </section>
</template>
