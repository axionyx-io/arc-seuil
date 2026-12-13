<script setup lang="ts">
// Studio de la tablette (V2-17/18, ADR-0031 ; coquille de MAQUETTE_STUDIO_COQUILLE.html, faisant foi) : un site de
// l'entité, ses onglets (Parcours, Apparence, Textes, déclarés par leurs lots dans studio/tabs.ts), la tablette simulée
// (le vrai kiosque, TabletTwin) et UN SEUL « Publier… ». Enregistrer n'est pas publier : rien ne change sur une tablette
// avant la publication, et jamais pendant un visiteur.
// Montage : data-layout (work-main | tablet-main | split) et data-twin (collapsed) sur <main class="studio-workspace"> ;
// l'onglet remplit seulement <section class="studio-work" data-tab="…">.
import {
  computed,
  defineAsyncComponent,
  nextTick,
  onBeforeUnmount,
  onMounted,
  onUpdated,
  ref,
  shallowRef,
  watch,
} from "vue";
import { useI18n } from "vue-i18n";
import { useRoute } from "vue-router";
import { api, ApiError } from "@/lib/api";
import { formatInZone } from "@/lib/datetime";
import LoadFailed from "@/components/LoadFailed.vue";
import TabletTwin from "@/app/components/TabletTwin.vue";
import PublishDialog from "@/app/studio/PublishDialog.vue";
import ConfirmDialog from "@/app/studio/ConfirmDialog.vue";
import { TAB_ORDER, studioTabs, type StudioLayout } from "@/app/studio/tabs";
import "@/app/studio/appearance/register";
import "@/app/studio/texts/register";
import { AA, formatRatio } from "@/lib/contrast";
import { LOGO_MIN_CONTRAST } from "@/kiosk/layout/logo_contrast";
import type { KioskState, Overview, PublishWhen, ReleaseRow } from "@/app/studio/types";
import type { TwinHandle } from "@/app/studio/journeys/labels";
import { followSkipLink } from "@/lib/skip_link";

const { t, locale } = useI18n();
const sites = ref<{ public_id: string; name: string }[]>([]);
const site = ref("");
const overview = ref<Overview | null>(null);
const loadError = ref<unknown>(null);
const busy = ref(false);
const message = ref("");
// Échec d'une action : toujours dit à l'écran (verdict du geste lot 4 : « Annuler » sans effet ni message).
const failure = ref("");
// Heure du serveur (jamais l'horloge du poste) : écart mesuré à chaque lecture.
const clockSkew = ref(0);
const now = ref(Date.now());
let tick: ReturnType<typeof setInterval> | undefined;
let refresh: ReturnType<typeof setInterval> | undefined;

const tabs = computed(() =>
  [...studioTabs()].sort((a, b) => TAB_ORDER.indexOf(a.key) - TAB_ORDER.indexOf(b.key)),
);
const activeKey = ref<string | null>(null);
// Adresse du Studio (?tab=journeys&type=<type>, lien « Parcours » de la fiche du type) : onglet et type demandés, lus à
// l'ouverture et au retour arrière (geste du 08/12 06h42 : le lien ouvrait l'onglet par défaut et le type « Visiteur »).
const route = useRoute();
const queryType = computed(() => (typeof route.query.type === "string" ? route.query.type : ""));
watch(
  () => route.query.tab,
  (tab) => {
    if (typeof tab === "string" && tabs.value.some((candidate) => candidate.key === tab))
      activeKey.value = tab;
  },
  { immediate: true },
);
const active = computed(() => tabs.value.find((tab) => tab.key === activeKey.value) ?? tabs.value[0] ?? null);
const activeComponent = shallowRef<ReturnType<typeof defineAsyncComponent> | null>(null);
watch(
  active,
  (tab) => {
    activeComponent.value = tab ? defineAsyncComponent(tab.component as never) : null;
  },
  { immediate: true },
);
const layout = computed<StudioLayout>(() => active.value?.layout ?? "tablet-main");
// Tablette repliée, retenue par onglet.
const collapsed = ref<Record<string, boolean>>({});
const twinCollapsed = computed(() => !!collapsed.value[active.value?.key ?? "_"]);
// Plein écran de la tablette (contrat §8.1, coquille af97f347) : une seule barre de sortie, toujours visible ;
// « Masquer la tablette » et « Plein écran » cachés ; Échap sort (un niveau par appui : la comparaison viendra avant) ;
// place d'onglet #studio-full-bar-slot, où l'onglet actif téléporte UN bandeau compact quand `full` est vrai.
const full = ref(false);
const fullButton = ref<HTMLButtonElement | null>(null);
const twinAside = ref<HTMLElement | null>(null);
// Recontrôle eae464db : la page derrière le plein écran est INERTE (ni clic, ni focus, ni lecteur d'écran) : chaque
// frère de chaque ancêtre de la colonne de la tablette reçoit `inert`, rendu à la sortie ; le focus va à la sortie.
let inerted: HTMLElement[] = [];
function setInert(on: boolean) {
  inerted.forEach((el) => (el.inert = false));
  inerted = [];
  if (!on || !twinAside.value) return;
  for (
    let node: HTMLElement | null = twinAside.value;
    node && node !== document.body;
    node = node.parentElement
  ) {
    for (const sibling of Array.from(node.parentElement?.children ?? [])) {
      if (sibling !== node && sibling instanceof HTMLElement && !sibling.inert) {
        sibling.inert = true;
        inerted.push(sibling);
      }
    }
  }
}
// Un élément rendu APRÈS l'entrée (rechargement toutes les 30 s, bandeau qui apparaît) est rendu inerte lui aussi.
onUpdated(() => {
  if (full.value) setInert(true);
});
function setFull(on: boolean) {
  full.value = on;
  if (!on) setInert(false); // tout de suite : un dialogue qui s'ouvre dans ce même tour n'est jamais inerte
  void nextTick(() => {
    if (on) {
      setInert(true);
      document.querySelector<HTMLButtonElement>("[data-testid='full-exit']")?.focus();
    } else if (!dialog.value && !confirm.value) {
      // Firefox (regeste G 07/12, mineur base+1) : après un tour au Tab dans la tablette, focus() sur un bouton de la page
      // laissait le focus dans le cadre. On le retire d'abord du cadre, puis on le rend à « Essayer la tablette ».
      const current = document.activeElement;
      if (current instanceof HTMLIFrameElement) {
        current.blur();
        window.focus();
      }
      fullButton.value?.focus();
    }
  });
}
function onFullKey(event: KeyboardEvent) {
  if (event.key !== "Escape" || !full.value) return;
  // Un dialogue ouvert garde son propre Échap (il se ferme d'abord).
  if (document.querySelector("dialog[open]")) return;
  event.preventDefault();
  setFull(false);
}
const orientation = ref<"landscape" | "portrait">("landscape");
const twinLocale = ref("fr");
const parts = ref<Record<string, unknown>>({});
// Jumeau : le BROUILLON enregistré (preview du serveur) + les modifications non
// enregistrées de l'onglet ; bascule « Voir la version publiée » = l'état servi tel quel. Après une publication, le
// jumeau est remonté (clé = version publiée) : il relit l'état servi sans recharger la page.
const showPublished = ref(false);
// Poignée du jumeau donnée à l'onglet (contrat §8) : brouillon NON enregistré d'une part, montré aussitôt.
// Contraste du logo mesuré dans le jumeau (DECISIONS 04h17) : avertissement sous 3:1, jamais un refus.
const logoContrast = ref<number | null>(null);
// Bloc « Texte » de l'accueil : couleur de texte peu lisible sur le fond RÉEL de sa zone, mesurée
// par la tablette simulée quel que soit l'onglet (un thème changé après coup) ; signalée ici et avant de publier.
const textBlockLow = ref<{ ratio: number; sample: string } | null>(null);
function onTwinMessage(event: MessageEvent) {
  const data = event.data as { source?: string; v?: number; type?: string; code?: string; detail?: unknown };
  const frame = document.querySelector<HTMLIFrameElement>("iframe.tablet-twin__screen");
  if (event.origin !== window.location.origin || !frame || event.source !== frame.contentWindow) return;
  if (
    data?.source !== "seuil-twin" ||
    data.v !== 1 ||
    data.type !== "notice" ||
    data.code !== "text_contrast"
  )
    return;
  const detail = data.detail as {
    present?: string[];
    low?: { key: string; ratio: number; sample: string }[];
  };
  if (!detail?.present?.some((key) => key.startsWith("block:"))) return; // accueil pas à l'écran : mesure gardée
  const lows = (detail.low ?? []).filter((item) => item.key.startsWith("block:"));
  textBlockLow.value = lows.length ? lows.reduce((a, b) => (b.ratio < a.ratio ? b : a)) : null;
}
onMounted(() => window.addEventListener("message", onTwinMessage));
onBeforeUnmount(() => window.removeEventListener("message", onTwinMessage));
const textBlockWarning = computed(() =>
  textBlockLow.value
    ? t("app.studio.text_block_contrast", {
        sample: textBlockLow.value.sample,
        ratio: formatRatio(textBlockLow.value.ratio, locale.value),
        minimum: formatRatio(AA, locale.value),
      })
    : null,
);
function onTwinNotice(code: string, value: number | null) {
  if (code === "logo_contrast")
    logoContrast.value = value !== null && value < LOGO_MIN_CONTRAST ? value : null;
}
// Poignée COMPLÈTE du contrat §8 (push, show, play) : l'onglet Parcours (E6) montre l'écran de la station choisie
// (twin.show) ; sans show, son clic levait une erreur et l'inspecteur ne s'ouvrait pas (CI d'assemblage du 07/12).
const twinScreen = ref("welcome");
const twin: TwinHandle = {
  push: (part: string, draft: unknown) => (parts.value = { ...parts.value, [part]: draft }),
  show: (screen: string) => (twinScreen.value = screen),
  play: () => (twinScreen.value = "welcome"),
};
// Un onglet choisi repart de l'accueil (l'Apparence se règle sur l'accueil, pas sur l'écran d'une station de Parcours).
watch(
  () => active.value?.key,
  () => (twinScreen.value = "welcome"),
);
// Évènements de la tablette simulée pour l'onglet actif (point 17 : dépôt d'un bloc, dépôt refusé, garde-fous mesurés) :
// un objet neuf à chaque évènement (seq), que l'onglet suit par un watch.
type TwinEvent = { seq: number; type: string; [key: string]: unknown };
const twinEvent = ref<TwinEvent | null>(null);
let twinEventSeq = 0;
function sendTwinEvent(event: Record<string, unknown> & { type: string }) {
  twinEventSeq += 1;
  twinEvent.value = { ...event, seq: twinEventSeq };
}
function onSaved() {
  parts.value = {}; // enregistré : le jumeau montre le brouillon du serveur (draft.parts)
  void load();
}
const twinParts = computed<Record<string, unknown>>(() =>
  showPublished.value ? {} : { ...(overview.value?.draft.parts ?? {}), ...parts.value },
);
const twinKey = computed(() => `${site.value}:${overview.value?.published?.id ?? "none"}`);

const dialog = ref<null | "publish" | "reschedule">(null);
const confirm = ref<null | "cancel" | "publish_now" | "restore">(null);
const restoreTarget = ref<ReleaseRow | null>(null);
const historyOpen = ref(false);
const nextNumber = computed(() => Math.max(0, ...(overview.value?.history ?? []).map((r) => r.number)) + 1);
const detailsOpen = ref(false);

const serverNow = computed(() => now.value + clockSkew.value);
const zone = computed(() => overview.value?.site.time_zone ?? "Europe/Zurich");
const when = (iso: string) => formatInZone(iso, locale.value, zone.value, "long");
const countdown = computed(() => {
  const at = overview.value?.scheduled ? Date.parse(overview.value.scheduled.publish_at) : 0;
  const minutes = Math.max(0, Math.ceil((at - serverNow.value) / 60000));
  return t("app.studio.bar.countdown", { hours: Math.floor(minutes / 60), minutes: minutes % 60 });
});
const counts = computed(() => {
  const result: Partial<Record<KioskState, number>> = {};
  for (const kiosk of overview.value?.kiosks ?? []) result[kiosk.state] = (result[kiosk.state] ?? 0) + 1;
  return result;
});
const summary = computed(() =>
  (Object.entries(counts.value) as [KioskState, number][])
    .map(([state, count]) => t(`app.studio.kiosks.summary.${state}`, { count }, count))
    .join(" · "),
);
const nothingToPublish = computed(
  () => !!overview.value && !overview.value.draft.changed_since_published && !overview.value.scheduled,
);

async function loadSites() {
  const response = await api<{ sites: { public_id: string; name: string }[] }>("/app/admin/sites");
  sites.value = response.sites;
  site.value ||= sites.value[0]?.public_id ?? "";
}
// Une seule réponse fait foi : la dernière demandée (au chargement, le choix du site et l'ouverture lançaient deux
// lectures ; la plus lente pouvait remplacer l'état montré après coup, spec « programmée déjà partie » instable).
let loadSeq = 0;
async function load() {
  if (!site.value) return;
  const seq = ++loadSeq;
  try {
    const sent = Date.now();
    const data = await api<Overview>(`/app/admin/kiosk_releases?site=${encodeURIComponent(site.value)}`);
    if (seq !== loadSeq) return;
    clockSkew.value = Date.parse(data.server_time) - Math.round((sent + Date.now()) / 2);
    overview.value = data;
    loadError.value = null;
  } catch (error) {
    if (seq === loadSeq) loadError.value = error;
  }
}
function failureReason(error: unknown): string {
  const payload =
    error instanceof ApiError
      ? (error.payload as { error?: string; problems?: Record<string, string[]> } | null)
      : null;
  const code = payload?.error;
  // Version reprise qui ne passe plus les garde-fous d'aujourd'hui (revue f1) : la raison lisible du serveur.
  if (code === "unpublishable" && payload?.problems)
    return t("app.studio.done.unpublishable", {
      problems: Object.values(payload.problems).flat().join(" "),
    });
  return code === "not_scheduled" || code === "not_restorable"
    ? t(`app.studio.done.${code}`)
    : t("app.studio.done.other");
}
async function act(path: string, method: string, body?: object, done?: string | (() => string)) {
  busy.value = true;
  message.value = "";
  failure.value = "";
  try {
    overview.value = await api<Overview>(path, { method, body: body ? JSON.stringify(body) : undefined });
    if (done) message.value = typeof done === "function" ? done() : done;
  } catch (error) {
    failure.value = t("app.studio.done.failed", { reason: failureReason(error) });
    await load(); // l'écran montre l'état réel (programmée déjà partie, version déjà en vigueur…)
  } finally {
    busy.value = false;
  }
}
function publish(request: PublishWhen) {
  void act(
    "/app/admin/kiosk_releases",
    "POST",
    { site: site.value, ...request },
    t("app.studio.done.published"),
  );
}
function reschedule(request: PublishWhen) {
  const id = overview.value?.scheduled?.id;
  if (id) void act(`/app/admin/kiosk_releases/${id}`, "PATCH", request, t("app.studio.done.rescheduled"));
}
// Retour arrière (plan du lot 4 §1.5) : la version choisie est republiée maintenant, sous un nouveau numéro.
function restore() {
  const target = restoreTarget.value;
  if (!target) return;
  const next = nextNumber.value;
  void act(`/app/admin/kiosk_releases/${target.id}/restore`, "POST", undefined, () =>
    t("app.studio.done.restored", { number: target.number, next }),
  );
}
function askRestore(row: ReleaseRow) {
  restoreTarget.value = row;
  confirm.value = "restore";
}
function cancelScheduled() {
  const id = overview.value?.scheduled?.id;
  if (id) void act(`/app/admin/kiosk_releases/${id}`, "DELETE", undefined, t("app.studio.done.cancelled"));
}
// « Publier maintenant » du bandeau (M6) : la version programmée telle quelle, ou le brouillon actuel s'il a changé.
function publishScheduledNow() {
  const id = overview.value?.scheduled?.id;
  if (id)
    void act(`/app/admin/kiosk_releases/${id}`, "PATCH", { when: "now" }, t("app.studio.done.published"));
}

watch(site, () => {
  parts.value = {};
  void load();
});
// Un dialogue d'action s'ouvre hors du plein écran (la page derrière serait inerte).
watch(
  [dialog, confirm],
  ([d, c]) => {
    if ((d || c) && full.value) setFull(false);
  },
  { flush: "sync" },
);
onMounted(async () => {
  try {
    const before = site.value;
    await loadSites();
    if (site.value === before) await load(); // sinon la surveillance du site a déjà lancé la lecture
  } catch (error) {
    loadError.value = error;
  }
  document.addEventListener("keydown", onFullKey);
  tick = setInterval(() => (now.value = Date.now()), 1000);
  refresh = setInterval(() => void load(), 30000);
});
onBeforeUnmount(() => {
  document.removeEventListener("keydown", onFullKey);
  setInert(false);
  clearInterval(tick);
  clearInterval(refresh);
});
</script>

<template>
  <div class="studio">
    <header class="studio-head">
      <h1>{{ t("app.studio.title") }}</h1>
      <label v-if="sites.length > 1" class="studio-site">
        {{ t("app.studio.site") }}
        <select v-model="site">
          <option v-for="s in sites" :key="s.public_id" :value="s.public_id">{{ s.name }}</option>
        </select>
      </label>
      <nav v-if="tabs.length" class="studio-tabs" :aria-label="t('app.studio.tabs_label')">
        <button
          v-for="tab in tabs"
          :key="tab.key"
          type="button"
          class="studio-tab"
          :aria-current="active?.key === tab.key ? 'page' : undefined"
          @click="activeKey = tab.key"
        >
          {{ t(tab.labelKey) }}
        </button>
      </nav>
      <a class="skip" href="#studio-twin" @click="followSkipLink">{{ t("app.studio.skip_to_tablet") }}</a>
      <button
        type="button"
        class="button"
        :disabled="!overview || busy || nothingToPublish"
        :title="nothingToPublish ? t('app.studio.nothing_to_publish') : undefined"
        data-testid="open-publish"
        @click="dialog = 'publish'"
      >
        {{ t("app.studio.publish_button") }}
      </button>
      <!-- Regeste f64f18b8 (remarque UX, Axionyx 23h51) : enregistrer ne publie pas, l'écran le dit toujours. -->
      <span
        v-if="overview?.published"
        class="studio-draft-status"
        :class="{
          'studio-draft-status--changed': overview.draft.changed_since_published && !overview.draft.initial,
        }"
        role="status"
        data-testid="draft-status"
      >
        {{
          overview.draft.initial
            ? t("app.studio.draft_status.initial", { number: overview.published.number })
            : overview.draft.changed_since_published
              ? t("app.studio.draft_status.changed")
              : t("app.studio.draft_status.same", { number: overview.published.number })
        }}
      </span>
    </header>

    <LoadFailed v-if="loadError && !overview" :error="loadError" @retry="load" />
    <p v-if="message" class="notice-info" role="status">{{ message }}</p>
    <p v-if="failure" class="notice-info studio-notice--alert" role="alert" data-testid="studio-failure">
      {{ failure }}
    </p>

    <section v-if="overview?.scheduled" class="studio-bar" data-testid="scheduled-bar" aria-live="polite">
      <p>
        <strong>{{
          t("app.studio.bar.scheduled", {
            when: when(overview.scheduled.publish_at),
            number: overview.scheduled.number,
          })
        }}</strong>
        · {{ countdown }}
      </p>
      <p v-if="overview.draft.changed_since_scheduled" class="studio-bar__warn" data-testid="draft-changed">
        {{ t("app.studio.bar.draft_changed") }}
      </p>
      <div class="studio-actions">
        <button
          v-if="overview.draft.changed_since_scheduled"
          type="button"
          class="button button--small"
          @click="dialog = 'publish'"
        >
          {{ t("app.studio.bar.update") }}
        </button>
        <button type="button" class="button button--ghost button--small" @click="dialog = 'reschedule'">
          {{ t("app.studio.bar.edit") }}
        </button>
        <button type="button" class="button button--ghost button--small" @click="confirm = 'cancel'">
          {{ t("app.studio.bar.cancel") }}
        </button>
        <button type="button" class="button button--ghost button--small" @click="confirm = 'publish_now'">
          {{ t("app.studio.bar.publish_now") }}
        </button>
      </div>
    </section>

    <p v-if="overview" class="studio-kiosks">
      <span>{{
        overview.published
          ? t("app.studio.kiosks.published", { number: overview.published.number })
          : t("app.studio.kiosks.none_published")
      }}</span>
      <span v-if="summary"> · {{ summary }}</span>
      <button type="button" class="link" :aria-expanded="detailsOpen" @click="detailsOpen = !detailsOpen">
        {{ t("app.studio.kiosks.details") }}
      </button>
    </p>
    <table v-if="overview && detailsOpen" class="table studio-kiosks__table">
      <thead>
        <tr>
          <th>{{ t("app.studio.kiosks.name") }}</th>
          <th>{{ t("app.studio.kiosks.state") }}</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="kiosk in overview.kiosks" :key="kiosk.id">
          <td>{{ kiosk.name }}</td>
          <td :data-state="kiosk.state">{{ t(`app.studio.kiosks.states.${kiosk.state}`) }}</td>
        </tr>
      </tbody>
    </table>

    <p v-if="overview && overview.history.length" class="studio-kiosks">
      <button
        type="button"
        class="link"
        :aria-expanded="historyOpen"
        data-testid="history-toggle"
        @click="historyOpen = !historyOpen"
      >
        {{ t("app.studio.history.toggle") }}
      </button>
    </p>
    <table v-if="overview && historyOpen" class="table studio-history" data-testid="history">
      <caption class="visually-hidden">
        {{
          t("app.studio.history.title")
        }}
      </caption>
      <thead>
        <tr>
          <th>{{ t("app.studio.history.number") }}</th>
          <th>{{ t("app.studio.history.state") }}</th>
          <th>{{ t("app.studio.history.when") }}</th>
          <th>{{ t("app.studio.history.author") }}</th>
          <th>
            <span class="visually-hidden">{{ t("app.studio.history.restore") }}</span>
          </th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="row in overview.history" :key="row.id" :data-number="row.number">
          <td>n°{{ row.number }}</td>
          <td>
            {{
              row.id === overview.published?.id
                ? t("app.studio.history.current")
                : t(`app.studio.history.states.${row.state}`)
            }}
          </td>
          <td>{{ when(row.publish_at) }}</td>
          <td>{{ row.author ?? "—" }}</td>
          <td>
            <button
              v-if="row.state === 'superseded'"
              type="button"
              class="button button--ghost button--small"
              :aria-label="t('app.studio.history.restore_label', { number: row.number })"
              :disabled="busy"
              @click="askRestore(row)"
            >
              {{ t("app.studio.history.restore") }}
            </button>
          </td>
        </tr>
      </tbody>
    </table>

    <main
      class="studio-workspace"
      :data-layout="layout"
      :data-twin="twinCollapsed && !full ? 'collapsed' : undefined"
      :data-full="full ? '' : undefined"
    >
      <section v-if="active" class="studio-work" :data-tab="active.key">
        <component
          :is="activeComponent"
          :site="site"
          :locale="twinLocale"
          :orientation="orientation"
          :published="overview?.published"
          :full="full"
          :twin="twin"
          :twin-event="twinEvent"
          v-bind="active.key === 'journeys' ? { initialType: queryType } : {}"
          @dirty="() => undefined"
          @saved="onSaved"
        />
      </section>
      <aside
        id="studio-twin"
        ref="twinAside"
        class="studio-twin"
        tabindex="-1"
        :aria-label="t('app.studio.tablet')"
      >
        <div
          v-if="full"
          class="studio-full-bar"
          role="toolbar"
          data-testid="full-bar"
          :aria-label="t('app.studio.full.bar')"
        >
          <span class="studio-full-bar__hint">{{ t("app.studio.full.hint") }}</span>
          <div id="studio-full-bar-slot" class="studio-full-bar__slot" data-slot="tab-full-bar"></div>
          <button type="button" class="button button--small" data-testid="full-exit" @click="setFull(false)">
            {{ t("app.studio.full.exit") }}
          </button>
        </div>
        <div class="studio-twin__tools">
          <button
            type="button"
            class="button button--ghost button--small"
            :aria-pressed="orientation === 'portrait'"
            @click="orientation = orientation === 'portrait' ? 'landscape' : 'portrait'"
          >
            {{ orientation === "portrait" ? t("app.studio.landscape") : t("app.studio.portrait") }}
          </button>
          <!-- V2-12 (règle de C) : le champ dans son libellé ; une aide ou une erreur sous le champ allonge ce bloc vers le
               bas sans renvoyer les boutons de la rangée à la ligne. -->
          <label class="studio-twin__field">
            <span class="sr-only">{{ t("app.studio.tablet_language") }}</span>
            <select v-model="twinLocale">
              <option value="fr">FR</option>
              <option value="de">DE</option>
              <option value="en">EN</option>
            </select>
          </label>
          <button
            v-if="!twinCollapsed || full"
            type="button"
            class="button button--ghost button--small"
            :aria-pressed="showPublished"
            data-testid="twin-published"
            @click="showPublished = !showPublished"
          >
            {{ showPublished ? t("app.studio.twin.show_draft") : t("app.studio.twin.show_published") }}
          </button>
          <button
            v-if="!full && !twinCollapsed"
            ref="fullButton"
            type="button"
            class="button button--ghost button--small"
            data-testid="full-enter"
            @click="setFull(true)"
          >
            {{ t("app.studio.full.enter") }}
          </button>
          <button
            v-if="active && !full"
            type="button"
            class="button button--ghost button--small"
            :aria-expanded="!twinCollapsed"
            @click="collapsed = { ...collapsed, [active.key]: !twinCollapsed }"
          >
            {{ twinCollapsed ? t("app.studio.show_tablet") : t("app.studio.hide_tablet") }}
          </button>
        </div>
        <TabletTwin
          v-if="site && overview && (!twinCollapsed || full)"
          :key="twinKey"
          :site="site"
          :orientation="orientation"
          :locale="twinLocale"
          :parts="twinParts"
          :screen="twinScreen"
          :label="t('app.studio.tablet')"
          :interactive="full"
          :arrange="active?.key === 'appearance' && !showPublished"
          @screen="(screen: string) => (twinScreen = screen)"
          @move="(move) => sendTwinEvent({ type: 'move', ...move })"
          @move-refused="(move) => sendTwinEvent({ type: 'move_refused', ...move })"
          @guards="(problems, zones, render) => sendTwinEvent({ type: 'guards', problems, zones, render })"
          @escape="full && setFull(false)"
          @notice="onTwinNotice"
        />
        <p
          v-if="logoContrast !== null"
          class="notice-info studio-notice--warn"
          role="status"
          data-testid="logo-contrast"
        >
          {{
            t("app.studio.logo_contrast", {
              ratio: formatRatio(logoContrast, locale),
              minimum: formatRatio(3, locale),
            })
          }}
        </p>
        <p
          v-if="textBlockWarning"
          class="notice-info studio-notice--warn"
          role="status"
          data-testid="text-block-contrast-twin"
        >
          {{ textBlockWarning }}
        </p>
      </aside>
    </main>

    <PublishDialog
      v-if="overview && dialog"
      :overview="overview"
      :server-now="serverNow"
      :reschedule="dialog === 'reschedule'"
      :warnings="textBlockWarning ? [textBlockWarning] : []"
      @submit="(request) => (dialog === 'reschedule' ? reschedule(request) : publish(request))"
      @close="dialog = null"
      @edit-scheduled="dialog = 'reschedule'"
      @cancel-scheduled="confirm = 'cancel'"
    />
    <ConfirmDialog
      v-if="overview?.scheduled && confirm === 'cancel'"
      :title="t('app.studio.confirm.cancel_title')"
      :message="
        overview.published
          ? t('app.studio.confirm.cancel_message', {
              number: overview.scheduled.number,
              published: overview.published.number,
            })
          : t('app.studio.confirm.cancel_message_none', { number: overview.scheduled.number })
      "
      :confirm="t('app.studio.confirm.cancel_confirm')"
      danger
      @confirm="cancelScheduled"
      @close="confirm = null"
    />
    <ConfirmDialog
      v-if="overview?.scheduled && confirm === 'publish_now'"
      :title="t('app.studio.confirm.now_title')"
      :message="
        overview.draft.changed_since_scheduled
          ? t('app.studio.confirm.now_changed', { number: overview.scheduled.number })
          : t('app.studio.confirm.now_message', { number: overview.scheduled.number })
      "
      :confirm="t('app.studio.confirm.now_scheduled', { number: overview.scheduled.number })"
      :alternative="
        overview.draft.changed_since_scheduled
          ? t('app.studio.confirm.now_draft', { number: overview.scheduled.number })
          : undefined
      "
      @confirm="publishScheduledNow"
      @alternative="publish({ when: 'now' })"
      @close="confirm = null"
    />

    <ConfirmDialog
      v-if="restoreTarget && confirm === 'restore'"
      :title="t('app.studio.confirm.restore_title', { number: restoreTarget.number })"
      :message="t('app.studio.confirm.restore_message', { number: restoreTarget.number, next: nextNumber })"
      :confirm="t('app.studio.confirm.restore_confirm', { number: restoreTarget.number })"
      @confirm="restore"
      @close="confirm = null"
    />
  </div>
</template>
