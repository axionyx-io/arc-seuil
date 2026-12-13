<script setup lang="ts">
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import { onMounted, reactive, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { api, ApiError, errorMessage } from "@/lib/api";
import { formatTimeInZone } from "@/lib/datetime";
import { useSessionStore } from "@/app/stores/session";
import DeskPolicyDialog from "@/app/components/DeskPolicyDialog.vue";
import DeskWalkIn from "@/app/components/DeskWalkIn.vue";
import DeskTasksDialog from "@/app/components/DeskTasksDialog.vue";
import StatusBadge from "@/components/StatusBadge.vue";
import LoadFailed from "@/components/LoadFailed.vue";
import type { DeskPolicy, DeskTask, RegistryData, RegistryRow } from "@/app/types";
// Registre d'un site (REC-01) : visites du jour ou d'une date choisie, toutes entités de l'accueil commun qui ont
// activé le registre partagé ; filtres statut, entité, hôte ; lecture seule, 50 lignes par page.
// Poste d'accueil (REC-04) : la réception marque « arrivé » ou « parti » et enregistre un visiteur sans rendez-vous.
const { t, locale } = useI18n();
const session = useSessionStore();
const desk = session.can("badges.manage");
const notice = ref<string | null>(null);
// Retour sur la ligne d'où part l'action ; arrivée sans pré-annonce : en tête, près du panneau.
const actionAt = ref("top");
function rowKey(row: RegistryRow) {
  return `row:${row.participation_id ?? row.check_in_id}`;
}
const walkIn = ref(false);
const walkInErrors = ref<Record<string, string>>({});
// Arrivée en attente d'un règlement : corps de la requête à renvoyer avec la signature ou le papier.
const pending = ref<{ body: Record<string, unknown>; policies: DeskPolicy[] } | null>(null);
// Arrivée en attente des tâches de l'intervenant (VIS-11) : corps à renvoyer avec tasks_confirmed.
const pendingTasks = ref<{ body: Record<string, unknown>; tasks: DeskTask[] } | null>(null);
const statuses = ["expected", "arrived", "left", "cancelled", "no_show"] as const;
const filters = reactive({ site: "", date: "", status: "", tenant: "", host: "", entrance: "" }); // entrance : ADM-16
const page = ref(1);
const data = ref<RegistryData | null>(null);
const error = ref<string | null>(null);
// Passage déjà ouvert pour cette personne sur ce site (URG-01, REC-05) : avertissement et lien vers « Sur site ».
const alreadyPresent = ref(false);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais « Aucune visite » ni
// les lignes d'un filtre précédent (les filtres restent, pour relancer).
const loadError = ref<unknown>(null);
async function load() {
  const query = new URLSearchParams({ page: String(page.value) });
  for (const [key, value] of Object.entries(filters)) if (value) query.set(key, value);
  try {
    data.value = await api<RegistryData>(`/app/registry?${query.toString()}`);
    if (data.value.site) filters.site = data.value.site.public_id;
    if (data.value.date) filters.date = data.value.date;
    loadError.value = null;
  } catch (e) {
    if (data.value) data.value = { ...data.value, rows: [], more: false };
    loadError.value = e;
  }
}
function time(iso: string | null) {
  return iso && data.value?.site ? formatTimeInZone(iso, locale.value, data.value.site.time_zone) : "";
}
async function arrive(body: Record<string, unknown>) {
  actionAt.value = body.participation ? `row:${String(body.participation)}` : "top";
  error.value = null;
  notice.value = null;
  alreadyPresent.value = false;
  walkInErrors.value = {};
  try {
    const result = await api<{ host: { name: string } }>("/app/check_ins", {
      method: "POST",
      body: JSON.stringify({ site: filters.site, ...body }),
    });
    pending.value = null;
    pendingTasks.value = null;
    walkIn.value = false;
    notice.value = t("app.desk.arrived", { host: result.host.name });
    await load();
  } catch (e) {
    const conflict = e instanceof ApiError && e.status === 409 ? (e.payload as { error?: string }) : null;
    if (conflict?.error === "already_present") {
      pending.value = null;
      pendingTasks.value = null;
      alreadyPresent.value = true;
    } else if (conflict?.error === "tasks_required") {
      pending.value = null;
      pendingTasks.value = { body, tasks: (conflict as { tasks: DeskTask[] }).tasks };
    } else if (e instanceof ApiError && e.status === 409) {
      pending.value = { body, policies: (e.payload as { policies: DeskPolicy[] }).policies };
    } else if (e instanceof ApiError && e.status === 422) {
      walkInErrors.value = (e.payload as { fields?: Record<string, string> }).fields ?? {};
      error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
    } else {
      error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
    }
  }
}
function signed(value: { signature: string | null; paper: boolean }) {
  if (!pending.value) return;
  const policies = pending.value.policies.map((p) => ({ id: p.id, version: p.version }));
  void arrive({ ...pending.value.body, signature: value.signature, paper_policy: value.paper, policies });
}
async function depart(row: RegistryRow) {
  if (!window.confirm(t("app.desk.depart_confirm", { name: row.visitor }))) return;
  actionAt.value = rowKey(row);
  error.value = null;
  notice.value = null;
  try {
    await api(`/app/check_ins/${row.check_in_id}/departure`, { method: "POST" });
    // V2-13 : rappel du badge numéroté à récupérer (mode « numéro »).
    notice.value = [
      t("app.desk.left", { name: row.visitor }),
      row.badge_number ? t("app.badges.number_return", { number: row.badge_number }) : "",
    ]
      .filter(Boolean)
      .join(" ");
    await load();
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
function refilter() {
  page.value = 1;
  void load();
}
watch(page, load);
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="registry">
    <div class="panel__head">
      <h1>{{ t("app.registry.title") }}</h1>
      <a
        v-if="filters.site"
        class="button button--small"
        data-action="paper-register"
        :href="`/app/registry/paper?site=${encodeURIComponent(filters.site)}&locale=${locale}`"
        target="_blank"
        rel="noopener"
        >{{ t("app.registry.paper") }}</a
      >
      <button v-if="desk && data?.today" type="button" class="button button--small" @click="walkIn = true">
        {{ t("app.desk.walk_in") }}
      </button>
    </div>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <template v-if="actionAt === 'top'">
      <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
      <p v-if="alreadyPresent" role="alert" class="flash flash--alert" data-testid="already-present">
        {{ t("app.desk.already_present") }}
        <RouterLink to="/presence" class="button button--small" data-action="open-current">{{
          t("app.desk.open_current")
        }}</RouterLink>
      </p>
      <p v-if="notice" role="status" class="flash flash--notice">{{ notice }}</p>
    </template>
    <DeskPolicyDialog v-if="pending" :policies="pending.policies" @submit="signed" @cancel="pending = null" />
    <DeskTasksDialog
      v-else-if="pendingTasks"
      :tasks="pendingTasks.tasks"
      @submit="arrive({ ...pendingTasks.body, tasks_confirmed: true })"
      @cancel="pendingTasks = null"
    />
    <DeskWalkIn
      v-else-if="walkIn && filters.site && !pendingTasks"
      :site="filters.site"
      :errors="walkInErrors"
      @submit="arrive"
      @cancel="walkIn = false"
    />
    <form v-if="data" class="filters" @submit.prevent="refilter">
      <label>
        {{ t("app.visits.site") }}
        <select v-model="filters.site" name="site" @change="refilter">
          <option v-for="site in data.sites" :key="site.public_id" :value="site.public_id">
            {{ site.name }}
          </option>
        </select>
      </label>
      <label>
        {{ t("app.visits.date") }}
        <input v-model="filters.date" type="date" name="date" @change="refilter" />
      </label>
      <label>
        {{ t("app.visits.status") }}
        <select v-model="filters.status" name="status" @change="refilter">
          <option value="">{{ t("app.registry.all") }}</option>
          <option v-for="status in statuses" :key="status" :value="status">
            {{ t(`app.visits.statuses.${status}`) }}
          </option>
        </select>
      </label>
      <label v-if="(data.tenants?.length ?? 0) > 1">
        {{ t("app.registry.tenant") }}
        <select v-model="filters.tenant" name="tenant" @change="refilter">
          <option value="">{{ t("app.registry.all") }}</option>
          <option v-for="name in data.tenants" :key="name" :value="name">{{ name }}</option>
        </select>
      </label>
      <label>
        {{ t("app.visits.host") }}
        <select v-model="filters.host" name="host" @change="refilter">
          <option value="">{{ t("app.registry.all") }}</option>
          <option v-for="name in data.hosts" :key="name" :value="name">{{ name }}</option>
        </select>
      </label>
      <label v-if="(data.site?.entrances?.length ?? 0) > 1">
        {{ t("app.emergency.entrance_filter") }}
        <select v-model="filters.entrance" name="entrance" @change="refilter">
          <option value="">{{ t("app.emergency.all_entrances") }}</option>
          <option v-for="option in data.site?.entrances" :key="option.key" :value="option.key">
            {{ option.name }}
          </option>
        </select>
      </label>
    </form>
    <p
      v-if="data?.auto_departures_yesterday"
      role="status"
      class="flash flash--notice"
      data-testid="auto-departures"
    >
      {{ t("app.registry.auto_departures_yesterday", { count: data.auto_departures_yesterday }) }}
    </p>
    <p v-if="data?.shared_hidden" class="muted" data-testid="registry-shared-hidden">
      {{ t("app.registry.shared_hidden") }}
    </p>
    <p v-if="data && !loadError && data.rows.length === 0" class="muted">{{ t("app.registry.none") }}</p>
    <ScrollRegion v-if="data && data.rows.length" :label="t('app.registry.title')">
      <table class="table" data-testid="registry-rows">
        <thead>
          <tr>
            <th>{{ t("app.registry.scheduled") }}</th>
            <th>{{ t("app.visits.visitors") }}</th>
            <th>{{ t("app.visits.host") }}</th>
            <th>{{ t("app.visits.status") }}</th>
            <th>{{ t("app.registry.passage") }}</th>
            <th v-if="desk">
              <span class="visually-hidden">{{ t("app.desk.actions") }}</span>
            </th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="(row, index) in data.rows" :key="index" :data-tenant="row.tenant">
            <td class="cell-time">
              <RouterLink v-if="row.visit_id" :to="`/visits/${row.visit_id}`">{{
                time(row.scheduled_at)
              }}</RouterLink>
              <span v-else>{{ time(row.scheduled_at) }}</span>
            </td>
            <td class="cell-person">
              <strong :title="row.visitor">{{ row.visitor }}</strong>
              <span v-if="row.company" :title="row.company">{{ row.company }}</span>
              <span v-if="row.people > 1" class="tag">{{
                t("app.visits.participants", { count: row.people })
              }}</span>
              <a
                v-if="row.photo"
                :href="`/app/check_ins/${row.check_in_id}/photo`"
                target="_blank"
                rel="noopener"
                class="link"
                data-testid="registry-photo"
                >{{ t("app.registry.photo") }}</a
              >
            </td>
            <td class="cell-host">
              {{ row.host }}<span v-if="data.site?.shared" class="cell-sub">{{ row.tenant }}</span>
            </td>
            <td><StatusBadge :status="row.status" :late="row.late" /></td>
            <td class="cell-passage">
              <template v-if="row.arrived_at">
                <span :title="t('app.registry.arrived')">{{ time(row.arrived_at) }}</span>
                <span v-if="row.left_at" :title="t('app.registry.left')"> → {{ time(row.left_at) }}</span>
                <span v-if="row.departure_origin === 'auto'" class="muted" data-testid="auto-departure">
                  ({{ t("app.registry.auto_departure") }})</span
                >
              </template>
              <span v-if="row.badge_number" class="tag" data-testid="registry-badge-number">{{
                t("app.badges.number_tag", { number: row.badge_number })
              }}</span>
            </td>
            <td v-if="desk">
              <button
                v-if="row.participation_id && row.status === 'expected' && data.today"
                type="button"
                class="button button--small"
                data-action="arrive"
                @click="arrive({ participation: row.participation_id })"
              >
                {{ t("app.desk.arrive") }}
              </button>
              <button
                v-else-if="row.check_in_id"
                type="button"
                class="button button--small"
                data-action="depart"
                @click="depart(row)"
              >
                {{ t("app.desk.depart") }}
              </button>
              <template v-if="actionAt === rowKey(row)">
                <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
                <p
                  v-if="alreadyPresent"
                  role="alert"
                  class="flash flash--alert"
                  data-testid="already-present"
                >
                  {{ t("app.desk.already_present") }}
                  <RouterLink to="/presence" class="button button--small" data-action="open-current">{{
                    t("app.desk.open_current")
                  }}</RouterLink>
                </p>
                <p v-if="notice" role="status" class="flash flash--notice">{{ notice }}</p>
              </template>
            </td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
    <nav v-if="data && (page > 1 || data.more)" class="app-nav">
      <button v-if="page > 1" type="button" class="link" @click="page -= 1">
        {{ t("app.visits.previous") }}
      </button>
      <button v-if="data.more" type="button" class="link" @click="page += 1">
        {{ t("app.visits.next") }}
      </button>
    </nav>
  </section>
</template>
