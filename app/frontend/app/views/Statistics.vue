<script setup lang="ts">
import { formatWallDate } from "@/lib/datetime";
import { computed, onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import LoadFailed from "@/components/LoadFailed.vue";
import type { ContractorHoursData, StatisticsData } from "@/app/types";
import ScheduledExports from "@/app/components/ScheduledExports.vue";
// Statistiques de l'entité (STA-01 à 03) : tuiles (visites, arrivées, taux de pré-annonce et de signature), visites par
// jour (une seule série : barres d'une teinte, sans légende, valeur au survol), ventilations en tableaux (qui servent
// aussi de vue tabulaire accessible), filtres de période et de site, export CSV des agrégats. Affluence (STA-04) :
// arrivées par heure du site (barres et tableau des heures non vides), heure de pointe, durée moyenne. Heures des
// intervenants par entreprise (STA-05), avec leur export CSV. Par entité (STA-01) : les seules entités où l'utilisateur
// lit les statistiques (le serveur choisit), l'entité courante marquée ; tout le reste du tableau est l'entité courante.
const { t, locale } = useI18n();
const filters = reactive({ range: "30d", from: "", to: "", site: "" });
const data = ref<StatisticsData | null>(null);
const contractors = ref<ContractorHoursData | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais les chiffres d'une
// période précédente sous la nouvelle (les filtres restent, pour relancer).
const loadError = ref<unknown>(null);
function query() {
  const q = new URLSearchParams();
  if (filters.from && filters.to) {
    q.set("from", filters.from);
    q.set("to", filters.to);
  } else q.set("range", filters.range);
  if (filters.site) q.set("site", filters.site);
  return q.toString();
}
const exportUrl = computed(() => `/app/statistics.csv?${query()}`);
const contractorsExportUrl = computed(() => `/app/statistics/contractors.csv?${query()}`);
// Seule la DERNIÈRE demande écrit à l'écran, pour ses deux requêtes (statistiques et heures des intervenants) : un
// changement de période relance load() pendant que la précédente court encore ; sa réponse, arrivée après, écrasait la
// nouvelle période (chiffres de 30 jours sous « 6 mois », alors que les liens CSV exportaient 6 mois). La demande
// précédente est aussi annulée (AbortController) ; son numéro garde la règle même si le réseau répond quand même.
let requestSeq = 0;
let inflight: AbortController | null = null;
async function load() {
  const seq = ++requestSeq;
  inflight?.abort();
  const controller = new AbortController();
  inflight = controller;
  try {
    const q = query();
    const [stats, hours] = await Promise.all([
      api<StatisticsData>(`/app/statistics?${q}`, { signal: controller.signal }),
      api<ContractorHoursData>(`/app/statistics/contractors?${q}`, { signal: controller.signal }),
    ]);
    if (seq !== requestSeq) return;
    data.value = stats;
    contractors.value = hours;
    loadError.value = null;
  } catch (e) {
    if (seq !== requestSeq) return;
    loadError.value = e;
  }
}
function preset(range: string) {
  Object.assign(filters, { range, from: "", to: "" });
  void load();
}
function percent(value: number | null) {
  return value === null ? "—" : new Intl.NumberFormat(locale.value, { style: "percent" }).format(value);
}
function day(iso: string) {
  return formatWallDate(iso, locale.value, { day: "numeric", month: "short" });
}
// Barres : hauteur proportionnelle au maximum de la période ; une barre de 0 reste une ligne fine sur l'axe.
const chart = computed(() => {
  const days = data.value?.by_day ?? [];
  const max = Math.max(1, ...days.map((d) => d.visits));
  const width = 640;
  const height = 160;
  const step = width / Math.max(1, days.length);
  return {
    width,
    height,
    max,
    bars: days.map((d, i) => {
      const h = Math.max(1, Math.round((d.visits / max) * (height - 4)));
      return { ...d, x: i * step + 1, y: height - h, w: Math.max(2, step - 2), h };
    }),
  };
});
// Durée moyenne : « 45 min » ou « 1 h 05 min ».
function duration(minutes: number | null) {
  if (minutes === null) return "—";
  if (minutes < 60) return t("app.stats.minutes", { n: minutes });
  return t("app.stats.hours_minutes", {
    h: Math.floor(minutes / 60),
    m: String(minutes % 60).padStart(2, "0"),
  });
}
function hourRange(hour: number | null) {
  return hour === null ? "—" : t("app.stats.hour_range", { from: hour, to: (hour + 1) % 24 });
}
function hoursValue(value: number) {
  return new Intl.NumberFormat(locale.value, { minimumFractionDigits: 1, maximumFractionDigits: 1 }).format(
    value,
  );
}
// Affluence : 24 barres (heure du site) ; le tableau ne garde que les heures qui ont des arrivées.
const hourChart = computed(() => {
  const cells = data.value?.by_hour ?? [];
  const max = Math.max(1, ...cells);
  const width = 480;
  const height = 120;
  const step = width / 24;
  return {
    width,
    height,
    max,
    bars: cells.map((count, hour) => {
      const h = Math.max(1, Math.round((count / max) * (height - 4)));
      return { hour, count, x: hour * step + 1, y: height - h, w: step - 2, h };
    }),
  };
});
// Une visite de groupe compte une arrivée par personne : dès que les arrivées dépassent les
// visites, une phrase le dit sous les tuiles, reliée aux deux tuiles (aria-describedby).
const groupArrivals = computed(() => !!data.value && data.value.totals.arrivals > data.value.totals.visits);
const busyHours = computed(() => hourChart.value.bars.filter((bar) => bar.count > 0));
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="statistics">
    <h1>{{ t("app.stats.title") }}</h1>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <form class="filters" @submit.prevent="load">
      <div class="actions" role="group" :aria-label="t('app.stats.period')">
        <button
          v-for="range in ['7d', '30d', '6m']"
          :key="range"
          type="button"
          :class="[
            'button',
            'button--small',
            filters.range === range && !filters.from ? '' : 'button--ghost',
          ]"
          :aria-pressed="filters.range === range && !filters.from"
          @click="preset(range)"
        >
          {{ t(`app.stats.ranges.${range}`) }}
        </button>
      </div>
      <label>
        {{ t("app.audit.from") }}
        <input v-model="filters.from" type="date" name="from" />
      </label>
      <label>
        {{ t("app.audit.to") }}
        <input v-model="filters.to" type="date" name="to" />
      </label>
      <label v-if="data">
        {{ t("app.visits.site") }}
        <select v-model="filters.site" name="site" @change="load">
          <option value="">{{ t("app.registry.all") }}</option>
          <option v-for="site in data.sites" :key="site.public_id" :value="site.public_id">
            {{ site.name }}
          </option>
        </select>
      </label>
      <button type="submit" class="button button--small">{{ t("app.audit.apply") }}</button>
      <a class="button button--small" :href="exportUrl" download data-action="export">{{
        t("app.stats.export")
      }}</a>
    </form>
    <template v-if="data && !loadError">
      <div class="tiles" data-testid="stat-tiles">
        <div class="tile" :aria-describedby="groupArrivals ? 'stat-arrivals-legend' : undefined">
          <strong>{{ data.totals.visits }}</strong
          ><span>{{ t("app.stats.visits") }}</span>
        </div>
        <div class="tile" :aria-describedby="groupArrivals ? 'stat-arrivals-legend' : undefined">
          <strong>{{ data.totals.arrivals }}</strong
          ><span>{{ t("app.stats.arrivals") }}</span>
        </div>
        <div class="tile">
          <strong>{{ data.totals.no_shows ?? 0 }}</strong
          ><span>{{ t("app.stats.no_shows") }}</span>
        </div>
        <div class="tile">
          <strong>{{ percent(data.rates.preannounce) }}</strong
          ><span>{{ t("app.stats.preannounce_rate") }}</span>
        </div>
        <div class="tile">
          <strong>{{ percent(data.rates.signature) }}</strong
          ><span>{{ t("app.stats.signature_rate") }}</span>
        </div>
        <div class="tile" data-testid="stat-peak-hour">
          <strong>{{ hourRange(data.peak_hour) }}</strong
          ><span>{{ t("app.stats.peak_hour") }}</span>
        </div>
        <div class="tile" data-testid="stat-average-stay">
          <strong>{{ duration(data.average_stay_min) }}</strong
          ><span>{{ t("app.stats.average_stay") }}</span>
        </div>
      </div>
      <p
        v-if="groupArrivals"
        id="stat-arrivals-legend"
        class="muted small"
        data-testid="stat-arrivals-legend"
      >
        {{ t("app.stats.arrivals_legend") }}
      </p>
      <figure class="chart" data-testid="chart-by-day">
        <figcaption>{{ t("app.stats.by_day") }}</figcaption>
        <svg
          :viewBox="`0 0 ${chart.width} ${chart.height}`"
          role="img"
          :aria-label="t('app.stats.by_day_label', { max: chart.max })"
          preserveAspectRatio="none"
          class="chart__svg"
        >
          <line
            :x1="0"
            :x2="chart.width"
            :y1="chart.height - 0.5"
            :y2="chart.height - 0.5"
            class="chart__axis"
          />
          <rect
            v-for="bar in chart.bars"
            :key="bar.day"
            :x="bar.x"
            :y="bar.y"
            :width="bar.w"
            :height="bar.h"
            rx="2"
            class="chart__bar"
          >
            <title>
              {{ day(bar.day) }} :
              {{ t("app.stats.bar_title", { visits: bar.visits, arrivals: bar.arrivals }) }}
            </title>
          </rect>
        </svg>
        <p class="muted small">
          {{ day(data.from) }} → {{ day(data.to) }} · {{ t("app.stats.max", { max: chart.max }, chart.max) }}
        </p>
      </figure>
      <figure class="chart" data-testid="chart-by-hour">
        <figcaption>{{ t("app.stats.by_hour") }}</figcaption>
        <svg
          :viewBox="`0 0 ${hourChart.width} ${hourChart.height}`"
          role="img"
          :aria-label="t('app.stats.by_hour_label', { max: hourChart.max })"
          preserveAspectRatio="none"
          class="chart__svg"
        >
          <line
            :x1="0"
            :x2="hourChart.width"
            :y1="hourChart.height - 0.5"
            :y2="hourChart.height - 0.5"
            class="chart__axis"
          />
          <rect
            v-for="bar in hourChart.bars"
            :key="bar.hour"
            :x="bar.x"
            :y="bar.y"
            :width="bar.w"
            :height="bar.h"
            rx="2"
            class="chart__bar"
          >
            <title>{{ t("app.stats.hour_title", { hour: bar.hour, count: bar.count }) }}</title>
          </rect>
        </svg>
        <p class="muted small">
          0 h → 23 h · {{ t("app.stats.max_hour", { max: hourChart.max }, hourChart.max) }}
        </p>
        <p v-if="data.hours_coverage !== null && data.hours_coverage < 1" class="muted small">
          {{ t("app.stats.coverage", { percent: percent(data.hours_coverage) }) }}
        </p>
      </figure>
      <table v-if="busyHours.length" class="table table--sticky stats-block" data-testid="stats-by-hour">
        <thead>
          <tr>
            <th>{{ t("app.stats.hour") }}</th>
            <th>{{ t("app.stats.arrivals") }}</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="bar in busyHours" :key="bar.hour">
            <td>{{ hourRange(bar.hour) }}</td>
            <td>{{ bar.count }}</td>
          </tr>
        </tbody>
      </table>
      <p v-else class="muted">{{ t("app.stats.no_hours") }}</p>
      <section class="stats-block" data-testid="stats-by_tenant-section">
        <h3>{{ t("app.stats.by_tenant") }}</h3>
        <table class="table table--sticky" data-testid="stats-by_tenant">
          <thead>
            <tr>
              <th>{{ t("app.stats.name") }}</th>
              <th>{{ t("app.stats.visits") }}</th>
              <th>{{ t("app.stats.arrivals") }}</th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="row in data.by_tenant ?? []"
              :key="row.name"
              :aria-current="row.current ? 'true' : undefined"
            >
              <td>
                {{ row.name }}
                <span v-if="row.current" class="muted small">({{ t("app.stats.current_tenant") }})</span>
              </td>
              <td>{{ row.visits }}</td>
              <td>{{ row.arrivals }}</td>
            </tr>
          </tbody>
        </table>
      </section>
      <div class="grid-3 stats-block">
        <section v-for="part in ['by_type', 'by_site', 'by_host']" :key="part">
          <h3>{{ t(`app.stats.${part}`) }}</h3>
          <table class="table table--sticky" :data-testid="`stats-${part}`">
            <thead>
              <tr>
                <th>{{ t("app.stats.name") }}</th>
                <th>{{ t("app.stats.visits") }}</th>
                <th>{{ t("app.stats.arrivals") }}</th>
              </tr>
            </thead>
            <tbody>
              <tr v-for="row in data[part as 'by_type' | 'by_site' | 'by_host']" :key="row.name">
                <td>{{ row.name }}</td>
                <td>{{ row.visits }}</td>
                <td>{{ row.arrivals }}</td>
              </tr>
            </tbody>
          </table>
        </section>
      </div>
      <section v-if="contractors && !loadError" class="stats-block" data-testid="stats-contractors">
        <h3>{{ t("app.stats.contractors") }}</h3>
        <p class="muted small">{{ t("app.stats.contractors_intro") }}</p>
        <table v-if="contractors.companies.length" class="table table--sticky">
          <thead>
            <tr>
              <th>{{ t("app.stats.company") }}</th>
              <th>{{ t("app.stats.visits") }}</th>
              <th>{{ t("app.stats.people") }}</th>
              <th>{{ t("app.stats.days") }}</th>
              <th>{{ t("app.stats.hours") }}</th>
              <th>{{ t("app.stats.open") }}</th>
            </tr>
          </thead>
          <tbody>
            <tr v-for="row in contractors.companies" :key="row.company ?? ''">
              <td>{{ row.company ?? t("app.stats.no_company") }}</td>
              <td>{{ row.visits }}</td>
              <td>{{ row.people }}</td>
              <td>{{ row.days }}</td>
              <td>{{ hoursValue(row.hours) }}</td>
              <td>{{ row.open }}</td>
            </tr>
          </tbody>
        </table>
        <p v-else class="muted">{{ t("app.stats.contractors_empty") }}</p>
        <a
          class="button button--small"
          :href="contractorsExportUrl"
          download
          data-action="export-contractors"
          >{{ t("app.stats.contractors_export") }}</a
        >
      </section>
    </template>
    <ScheduledExports :sites="data?.sites ?? []" />
  </section>
</template>
