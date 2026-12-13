<script setup lang="ts">
import { computed, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { formatInZone, formatTimeInZone } from "@/lib/datetime";
import { useSessionStore } from "@/app/stores/session";
import Icon from "@/components/Icon.vue";
import Kiosks from "@/app/views/Kiosks.vue";
import FirstSteps from "@/app/components/FirstSteps.vue";
import LoadFailed from "@/components/LoadFailed.vue";
import { firstStepsVisible } from "@/lib/firstSteps";
import type { PresenceData, PresenceRow, RegistryData, RegistryRow, VisitRow } from "@/app/types";
// Accueil du back-office (ADR-0027) : chiffres du jour du site (attendus, sur site, partis), prochaines arrivées et
// actions courantes, selon les permissions ; kiosques de l'entité pour l'administrateur.
const { t, locale } = useI18n();
const session = useSessionStore();
const canRegistry = session.can("visits.read_all") || session.can("registry.read_site");
const counts = ref<Record<"expected" | "arrived" | "left", number | null>>({
  expected: null,
  arrived: null,
  left: null,
});
const next = ref<RegistryRow[]>([]);
// Attendus dont la plage est passée sans arrivée : l'accueil le dit au lieu de « aucune arrivée attendue » à côté du
// chiffre « Attendus » (refonte visuelle 27/11, point 21).
const late = ref(0);
// Accueil de l'hôte (sans registre) : ses prochaines visites et ses visiteurs sur site (VIS-09, revue du 12/11, T14).
const hostView = !canRegistry && session.can("visits.read_own");
const myVisits = ref<VisitRow[]>([]);
const myPresent = ref<PresenceRow[]>([]);
const presentZone = ref("");
const site = ref<RegistryData["site"]>();
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais « Aucune arrivée
// attendue » ni « Aucune visite à venir » (avant : erreur avalée, l'accueil affirmait qu'il n'y avait rien).
const loadError = ref<unknown>(null);
const actions = computed(() =>
  [
    {
      to: "/visits/new",
      label: t("app.visits.new"),
      icon: "plus",
      show: session.can("visits.create_any") || session.can("visits.create_own"),
    },
    { to: "/registry", label: t("app.registry.title"), icon: "clipboard", show: canRegistry },
    {
      to: "/presence",
      label: t("app.presence.title"),
      icon: "users",
      show: session.can("presence.read_all"),
    },
    {
      to: "/emergency",
      label: t("app.emergency.title"),
      icon: "alert",
      show: session.can("evacuation.manage"),
    },
  ].filter((a) => a.show),
);
function time(iso: string) {
  return site.value ? formatTimeInZone(iso, locale.value, site.value.time_zone) : "";
}
async function loadHost() {
  const [upcoming, presence] = await Promise.all([
    api<{ visits: VisitRow[] }>("/app/visits?tab=upcoming"),
    session.can("presence.read_own") ? api<PresenceData>("/app/presence") : Promise.resolve(null),
  ]);
  myVisits.value = upcoming.visits.slice(0, 5);
  myPresent.value = presence?.rows ?? [];
  presentZone.value = presence?.site?.time_zone ?? "";
}
async function load() {
  if (hostView) return loadHost();
  if (!canRegistry) return;
  const [expected, arrived, left] = await Promise.all(
    (["expected", "arrived", "left"] as const).map((status) =>
      api<RegistryData>(`/app/registry?status=${status}`),
    ),
  );
  site.value = expected.site;
  counts.value = { expected: expected.total ?? 0, arrived: arrived.total ?? 0, left: left.total ?? 0 };
  // Prochaines arrivées : visites dont la plage (heure prévue + durée) n'est pas finie ; une visite dépassée reste
  // « attendue » au registre jusqu'au soir, puis devient « absente » (REC-01, revue du 12/11, T6).
  // Heure du serveur, pas celle du poste (une horloge de poste fausse ne doit pas masquer une arrivée).
  const now = expected.server_time ? Date.parse(expected.server_time) : Date.now();
  const upcoming = expected.rows.filter(
    (row) => Date.parse(row.scheduled_at) + (row.duration_min ?? 0) * 60_000 > now,
  );
  next.value = upcoming.slice(0, 6);
  // Registre paginé (50 lignes) : au-delà, seuls les retards de la première page sont comptés.
  late.value = expected.more
    ? expected.rows.length - upcoming.length
    : (expected.total ?? 0) - upcoming.length;
}
async function refresh() {
  try {
    await load();
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
onMounted(refresh);
</script>
<template>
  <div class="page-header">
    <div>
      <h1>{{ t("app.home") }}</h1>
      <p v-if="site" class="page-sub">{{ site.name }}</p>
    </div>
  </div>
  <FirstSteps v-if="firstStepsVisible" />
  <LoadFailed v-if="loadError" :error="loadError" @retry="refresh" />
  <section v-if="canRegistry" class="kpis" data-testid="home-kpis" :aria-label="t('app.dashboard.today')">
    <RouterLink to="/registry" class="kpi">
      <span class="kpi-label"><Icon name="clock" :size="16" />{{ t("app.dashboard.expected") }}</span>
      <span class="kpi-value" data-kpi="expected">{{ counts.expected ?? "–" }}</span>
    </RouterLink>
    <RouterLink to="/presence" class="kpi">
      <span class="kpi-label"><Icon name="users" :size="16" />{{ t("app.dashboard.on_site") }}</span>
      <span class="kpi-value" data-kpi="arrived">{{ counts.arrived ?? "–" }}</span>
    </RouterLink>
    <RouterLink to="/registry" class="kpi">
      <span class="kpi-label"><Icon name="logout" :size="16" />{{ t("app.dashboard.left") }}</span>
      <span class="kpi-value" data-kpi="left">{{ counts.left ?? "–" }}</span>
    </RouterLink>
  </section>
  <div v-if="actions.length" class="actions-row">
    <RouterLink
      v-for="(action, index) in actions"
      :key="action.to"
      :to="action.to"
      class="button"
      :class="{ 'button--ghost': index > 0 }"
    >
      <Icon :name="action.icon" :size="18" />{{ action.label }}
    </RouterLink>
  </div>
  <section v-if="canRegistry" class="panel" data-testid="home-next">
    <div class="panel__head">
      <h2>{{ t("app.dashboard.next") }}</h2>
      <RouterLink to="/registry" class="button button--small button--ghost">{{
        t("app.dashboard.all")
      }}</RouterLink>
    </div>
    <p v-if="late > 0" class="muted" data-testid="home-late">
      {{ t("app.dashboard.late", { count: late }, late) }}
    </p>
    <p v-if="!next.length && !loadError" class="muted">
      {{ late > 0 ? t("app.dashboard.none_more") : t("app.dashboard.none") }}
    </p>
    <ul v-else class="next-list">
      <li v-for="(row, index) in next" :key="index" class="next-row">
        <span class="next-time">{{ time(row.scheduled_at) }}</span>
        <span class="next-who">
          <strong :title="row.visitor">{{ row.visitor }}</strong>
          <span v-if="row.company" :title="row.company">{{ row.company }}</span>
        </span>
        <span class="muted">{{ row.host }}</span>
      </li>
    </ul>
  </section>
  <section v-if="hostView" class="panel" data-testid="home-my-visits">
    <div class="panel__head">
      <h2>{{ t("app.dashboard.my_upcoming") }}</h2>
      <RouterLink to="/visits" class="button button--small button--ghost">{{
        t("app.dashboard.my_all")
      }}</RouterLink>
    </div>
    <p v-if="!myVisits.length && !loadError" class="muted">{{ t("app.dashboard.my_none") }}</p>
    <ul v-else class="next-list">
      <!-- Date et heure sur une ligne (ordre d'Axionyx du 28/11 : « 28 nov. / 2026, / 10:00 »). -->
      <li v-for="visit in myVisits" :key="visit.public_id" class="next-row next-row--dated">
        <span class="next-time">{{ formatInZone(visit.scheduled_at, locale, visit.time_zone) }}</span>
        <span class="next-who">
          <strong>{{ visit.visitors.map((v) => v.name).join(", ") }}</strong>
        </span>
        <span class="muted">{{ visit.site }}</span>
      </li>
    </ul>
  </section>
  <section v-if="hostView && session.can('presence.read_own')" class="panel" data-testid="home-my-present">
    <div class="panel__head">
      <h2>{{ t("app.dashboard.my_present") }}</h2>
    </div>
    <p v-if="!myPresent.length && !loadError" class="muted">{{ t("app.dashboard.my_present_none") }}</p>
    <ul v-else class="next-list">
      <li v-for="(row, index) in myPresent" :key="row.check_in_id ?? index" class="next-row">
        <span class="next-time">{{
          presentZone ? formatTimeInZone(row.arrived_at, locale, presentZone) : ""
        }}</span>
        <span class="next-who">
          <strong>{{ row.visitor }}</strong>
          <span v-if="row.company">{{ row.company }}</span>
        </span>
        <span class="muted">{{ row.visitor_type }}</span>
      </li>
    </ul>
  </section>
  <Kiosks v-if="session.can('settings.manage')" />
</template>
