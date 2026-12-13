<script setup lang="ts">
import Pager from "@/app/components/Pager.vue";
import { onMounted, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { takePendingNotice } from "@/lib/notice";
import { formatInZone } from "@/lib/datetime";
import { useSessionStore } from "@/app/stores/session";
import type { VisitRow } from "@/app/types";
import StatusBadge from "@/components/StatusBadge.vue";
import InvitationsPanel from "@/app/components/InvitationsPanel.vue";
import LoadFailed from "@/components/LoadFailed.vue";
// « Mes visites » de l'hôte, ou registre de la réception (VIS-09) : à venir, en cours, passées ; 20 par page.
const { t, locale } = useI18n();
const session = useSessionStore();
const tabs = ["upcoming", "current", "past"] as const;
const tab = ref<(typeof tabs)[number]>("upcoming");
const page = ref(1);
const visits = ref<VisitRow[]>([]);
const more = ref(false);
const perPage = ref(20);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais « Aucune visite ».
const loadError = ref<unknown>(null);
const notice = ref<string | null>(takePendingNotice());
async function load() {
  try {
    const result = await api<{ visits: VisitRow[]; more: boolean; per_page: number }>(
      `/app/visits?tab=${tab.value}&page=${page.value}`,
    );
    visits.value = result.visits;
    more.value = result.more;
    perPage.value = result.per_page;
    loadError.value = null;
  } catch (e) {
    visits.value = []; // jamais les lignes d'un autre onglet ou d'une autre page sous l'alerte
    more.value = false;
    loadError.value = e;
  }
}
watch(tab, () => {
  page.value = 1;
  void load();
});
watch(page, load);
onMounted(load);
</script>
<template>
  <section class="panel">
    <div class="panel__head">
      <h1>{{ t("app.visits.title") }}</h1>
      <RouterLink
        v-if="session.can('visits.create_any') || session.can('visits.create_own')"
        class="button button--small"
        to="/visits/new"
        >{{ t("app.visits.new") }}</RouterLink
      >
    </div>
    <InvitationsPanel
      v-if="session.can('visits.create_any') || session.can('visits.create_own')"
      @changed="load"
    />
    <nav class="app-nav" role="tablist">
      <button
        v-for="name in tabs"
        :key="name"
        type="button"
        role="tab"
        class="link"
        :aria-selected="tab === name"
        :data-tab="name"
        @click="tab = name"
      >
        {{ t(`app.visits.tabs.${name}`) }}
      </button>
    </nav>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <p v-if="notice" role="status" class="flash flash--notice">{{ notice }}</p>
    <p v-if="!loadError && visits.length === 0" class="muted">{{ t("app.visits.none") }}</p>
    <Pager v-model:page="page" :more="more" :count="visits.length" :per-page="perPage" />
    <table v-if="visits.length" class="table" data-testid="visits">
      <thead>
        <tr>
          <th>{{ t("app.visits.when") }}</th>
          <th>{{ t("app.visits.visitors") }}</th>
          <th>{{ t("app.visits.host") }}</th>
          <th>{{ t("app.visits.site") }}</th>
          <th>{{ t("app.visits.status") }}</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="visit in visits" :key="visit.public_id">
          <td>
            <RouterLink :to="`/visits/${visit.public_id}`" data-action="open">{{
              formatInZone(visit.scheduled_at, locale, visit.time_zone)
            }}</RouterLink>
          </td>
          <td>
            <span v-for="(visitor, i) in visit.visitors" :key="i"
              ><span>{{ visitor.name }}</span
              ><template v-if="visitor.company"
                >{{ " " }}<span class="muted">({{ visitor.company }})</span></template
              ><span v-if="i < visit.visitors.length - 1">, </span></span
            >
            <span v-if="visit.participants_count > visit.visitors.length" class="tag">{{
              t("app.visits.participants", { count: visit.participants_count })
            }}</span>
          </td>
          <td>{{ visit.host }}</td>
          <td>{{ visit.site }}</td>
          <td><StatusBadge :status="visit.status" :late="visit.late" /></td>
        </tr>
      </tbody>
    </table>
  </section>
</template>
