<script setup lang="ts">
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import StaleNotice from "@/app/components/StaleNotice.vue";
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, ApiError } from "@/lib/api";
import { formatTimeInZone } from "@/lib/datetime";
import HoldButton from "@/app/components/HoldButton.vue";
import SmsPreview from "@/app/components/SmsPreview.vue";
import type { EmergencyData } from "@/app/types";
import { useSessionStore } from "@/app/stores/session";
import LoadFailed from "@/components/LoadFailed.vue";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
// Liste d'urgence et évacuation (URG-01, URG-02, URG-04) : pendant une évacuation, toutes les entités du site
// (Q-L2-2) ; déclenchement par un appui maintenu de 1,5 s (Q-L2-7), réel ou exercice ; chronomètre calé sur l'heure
// du serveur ; bandeau EXERCICE impossible à manquer ; actualisation toutes les 5 s.
const { t, locale } = useI18n();
const session = useSessionStore();
// Liste imprimable (URG-05) : PDF généré par le serveur, sans adaptateur.
const printable = ["evacuation.manage", "export.all", "export.emergency"].some((p) => session.can(p));
const data = ref<EmergencyData | null>(null);
const site = ref("");
// ADM-16 : liste d'une seule entrée (vide = toutes).
const entrance = ref("");
const drill = ref(true);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer » ; la dernière liste reçue reste
// affichée sous l'alerte (actualisée toutes les 5 s), jamais « Personne sur site » à la place.
const loadError = ref<unknown>(null);
// Dernière lecture réussie (heure du serveur et heure de réception) : après un échec, la liste gardée dit de quand elle
// date.
const lastRead = ref<{ at: string; receivedAt: number } | null>(null);
const stale = computed(() => !!loadError.value && !!lastRead.value && !!data.value);
const now = ref(Date.now());
let offset = 0; // horloge du serveur moins horloge du poste
let refresh: ReturnType<typeof setInterval> | undefined;
let clock: ReturnType<typeof setInterval> | undefined;
async function load() {
  try {
    const params = new URLSearchParams();
    if (site.value) params.set("site", site.value);
    if (entrance.value) params.set("entrance", entrance.value);
    const query = params.toString() ? `?${params}` : "";
    data.value = await api<EmergencyData>(`/app/emergency${query}`);
    if (data.value.site) site.value = data.value.site.public_id;
    if (data.value.server_time) offset = Date.parse(data.value.server_time) - Date.now();
    lastRead.value = { at: data.value.server_time ?? new Date().toISOString(), receivedAt: Date.now() };
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
const elapsed = computed(() => {
  const started = data.value?.evacuation?.started_at;
  if (!started) return "";
  const seconds = Math.max(0, Math.floor((now.value + offset - Date.parse(started)) / 1000));
  const hh = Math.floor(seconds / 3600);
  const mm = String(Math.floor((seconds % 3600) / 60)).padStart(2, "0");
  const ss = String(seconds % 60).padStart(2, "0");
  return hh ? `${hh}:${mm}:${ss}` : `${mm}:${ss}`;
});
// Échec d'une action à côté de son bouton ; le succès se voit à l'écran (bandeau, chrono,
// compte rendu des SMS, rapport).
const fb = useActionFeedback();
async function start() {
  fb.clear();
  try {
    await api("/app/evacuations", {
      method: "POST",
      body: JSON.stringify({ site: site.value, drill: drill.value }),
    });
  } catch (e) {
    if (!(e instanceof ApiError && e.status === 409)) fb.fail("start", e);
  }
  await load();
}
// Rapport post-évacuation (URG-06) de la dernière évacuation terminée : compteurs, puis PDF nominatif de l'entité.
interface EvacuationReport {
  drill: boolean;
  duration_s: number;
  people: number | null;
  safe: number | null;
  left: number | null;
  missing: number | null;
  missing_here: number;
  points: Record<string, number>;
}
const report = ref<EvacuationReport | null>(null);
const reportError = ref<unknown>(null); // avant : un clic sur « Voir le bilan » sans réponse ne faisait rien, en silence
async function loadReport() {
  const last = data.value?.last_ended;
  if (!last || data.value?.evacuation) return;
  try {
    report.value = (
      await api<{ report: EvacuationReport }>(`/app/evacuations/${last.public_id}/report`)
    ).report;
    reportError.value = null;
  } catch (e) {
    report.value = null;
    reportError.value = e;
  }
}
// SMS d'évacuation aux visiteurs présents (URG-07) : évacuation réelle, ou exercice sur choix explicite ; une fois.
const smsInDrill = ref(false);
const smsResult = ref<string | null>(null);
// Avancement de l'envoi (job hors verrou) : compteurs par statut, relus avec la liste toutes les 5 s.
const smsUnavailable = ref(false); // refus « unavailable » de l'envoi, gardé jusqu'au rechargement de la page
// Colonne « État » seulement pendant une évacuation, ou si une ligne en porte un (tour du CDC du 28/11, URG-01) : hors
// évacuation, elle restait vide sur toutes les lignes.
const showState = computed(
  () => !!data.value?.evacuation || !!data.value?.rows.some((row) => row.mark || row.left_at),
);
const smsCounts = computed<Record<string, number>>(() => data.value?.evacuation?.sms ?? {});
const smsTotal = computed(() => Object.values(smsCounts.value).reduce((a, b) => a + b, 0));
// Démonstration, SMS remis par e-mail (refonte visuelle 27/11, points 9 et 18) : aperçu du SMS envoyé, dès que la liste
// est figée (texte fixe de l'alerte, rendu par le serveur ; destinataires comptés, heure du site).
const smsDemoPreview = computed(() => {
  const evacuation = data.value?.evacuation;
  if (!data.value?.sms_demo_email || !data.value.sms_demo_preview || !evacuation) return null;
  if (!evacuation.sms_sent_at && smsTotal.value === 0) return null;
  const count = evacuation.sms_sent_at ? (evacuation.sms_count ?? 0) : smsTotal.value;
  return {
    body: data.value.sms_demo_preview,
    recipients: t("app.emergency.sms.demo_recipients", { count }, count),
    time: time(evacuation.sms_sent_at ?? data.value.server_time ?? null),
  };
});
const smsBusy = computed(() => (smsCounts.value.pending ?? 0) + (smsCounts.value.sending ?? 0) > 0);
// Compte rendu de l'envoi (tour du CDC du 28/11, lot B, B2) : chaque présent est compté une fois (destinataires de cet
// envoi, sans accord SMS pendant un exercice, sans numéro utilisable, déjà prévenus lors d'un envoi précédent), sans nom.
// Un constat figé, jamais « en cours » : l'avancement se lit sur « Envoi des SMS en cours » puis « SMS envoyé ».
function smsReport(
  result: {
    queued: number;
    without_phone: number;
    without_consent?: number;
    already_sent?: number;
    reason?: string | null;
  },
  drill: boolean,
): string {
  // Personne à prévenir : « Aucun SMS envoyé » et pourquoi, en tête (contrôle d'Axionyx du 28/11, lot C, c2).
  const none = result.reason ? `${t(`app.emergency.sms.none.${result.reason}`)} ` : "";
  const parts = [t("app.emergency.sms.result.queued", { count: result.queued })];
  if (drill || result.without_consent)
    parts.push(t("app.emergency.sms.result.without_consent", { count: result.without_consent ?? 0 }));
  parts.push(t("app.emergency.sms.result.without_phone", { count: result.without_phone }));
  if (result.already_sent)
    parts.push(t("app.emergency.sms.result.already_sent", { count: result.already_sent }));
  return `${none}${parts.join(locale.value === "fr" ? " ; " : "; ")}.`;
}
async function sendSms() {
  const evacuation = data.value?.evacuation;
  if (!evacuation) return;
  fb.clear();
  try {
    const result = await api<{
      queued: number;
      without_phone: number;
      without_consent?: number;
      already_sent?: number;
      reason?: string | null;
    }>(`/app/evacuations/${evacuation.public_id}/sms`, {
      method: "POST",
      body: JSON.stringify({ drill_confirmed: evacuation.drill && smsInDrill.value }),
    });
    smsResult.value = smsReport(result, evacuation.drill);
  } catch (e) {
    // Passerelle devenue indisponible entre l'affichage et l'envoi (422 « unavailable ») : la consigne de repli (vive
    // voix, appel sur la liste) remplace le bouton, jamais l'erreur générique (recette CDC du gel 9c03b31d, LOW URG-07).
    const reason = e instanceof ApiError ? (e.payload as { error?: string } | null)?.error : undefined;
    if (e instanceof ApiError && e.status === 422 && reason === "unavailable") smsUnavailable.value = true;
    else if (!(e instanceof ApiError && e.status === 409)) fb.fail("sms", e);
  }
  await load();
}
async function finish() {
  const evacuation = data.value?.evacuation;
  if (!evacuation || !window.confirm(t("app.emergency.end_confirm"))) return;
  fb.clear();
  try {
    await api(`/app/evacuations/${evacuation.public_id}/end`, { method: "PATCH" });
  } catch (e) {
    fb.fail("end", e);
  }
  await load();
  await loadReport();
}
function time(iso: string | null) {
  return iso && data.value?.site ? formatTimeInZone(iso, locale.value, data.value.site.time_zone) : "";
}
onMounted(() => {
  void load();
  refresh = setInterval(load, 5000);
  clock = setInterval(() => (now.value = Date.now()), 1000);
});
onBeforeUnmount(() => {
  if (refresh) clearInterval(refresh);
  if (clock) clearInterval(clock);
});
// Secondes sous une minute, minutes et secondes au-delà (audit neutre du 26/11 : 10, 27 et 59 s affichées « 1 min »).
function durationLabel(seconds: number) {
  if (seconds < 60) return t("app.emergency.report.duration_seconds", { seconds });
  return t("app.emergency.report.duration_minutes", {
    minutes: Math.floor(seconds / 60),
    seconds: String(seconds % 60).padStart(2, "0"),
  });
}
</script>
<template>
  <section class="panel" data-testid="emergency">
    <p v-if="data?.evacuation?.drill" class="banner-drill" data-testid="banner-drill">
      {{ t("app.emergency.drill_banner") }}
    </p>
    <p v-else-if="data?.evacuation" class="banner-real" data-testid="banner-real">
      {{ t("app.emergency.real_banner") }}
    </p>
    <div class="panel__head">
      <h1>{{ t("app.emergency.title") }}</h1>
      <p v-if="data?.evacuation" class="chrono" data-testid="chrono" aria-live="off">{{ elapsed }}</p>
    </div>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <form v-if="data" class="filters" @submit.prevent>
      <label>
        {{ t("app.visits.site") }}
        <select v-model="site" name="site" @change="load">
          <option v-for="option in data.sites" :key="option.public_id" :value="option.public_id">
            {{ option.name }}
          </option>
        </select>
      </label>
      <label v-if="(data.site?.entrances?.length ?? 0) > 1">
        {{ t("app.emergency.entrance_filter") }}
        <select v-model="entrance" name="entrance" @change="load">
          <option value="">{{ t("app.emergency.all_entrances") }}</option>
          <option v-for="option in data.site?.entrances" :key="option.key" :value="option.key">
            {{ option.name }}
          </option>
        </select>
      </label>
      <a
        v-if="printable && data.site"
        class="button button--small"
        data-action="pdf"
        :href="`/app/emergency.pdf?site=${encodeURIComponent(data.site.public_id)}${entrance ? `&entrance=${encodeURIComponent(entrance)}` : ''}`"
        target="_blank"
        rel="noopener"
        >{{ t("app.emergency.pdf") }}</a
      >
    </form>
    <div v-if="data?.evacuation" class="actions">
      <p class="muted">
        {{
          t("app.emergency.started", {
            time: time(data.evacuation.started_at),
            who: data.evacuation.triggered_by ?? "—",
            tenant: data.evacuation.tenant_name,
          })
        }}
      </p>
      <RouterLink
        class="button"
        :to="`/evacuations/${data.evacuation.public_id}/roll-call`"
        data-action="roll-call"
      >
        {{ t("app.emergency.roll_call") }}
      </RouterLink>
      <button type="button" class="button button--danger" data-action="end" @click="finish">
        {{ t("app.emergency.end") }}
      </button>
      <ActionFeedback :feedback="fb" at="end" />
    </div>
    <div v-if="data?.evacuation" class="actions" data-testid="evacuation-sms">
      <p v-if="data.sms_simulated" class="flash flash--notice" role="status" data-testid="sms-simulated">
        {{ t("app.emergency.sms.simulated") }}
      </p>
      <p v-if="data.sms_demo_email && !smsDemoPreview" class="muted" data-testid="sms-demo-note">
        {{ t("app.notifications.demo_sms.note") }}
      </p>
      <p v-if="data.evacuation.sms_sent_at" class="muted" data-testid="sms-sent">
        {{
          t("app.emergency.sms.sent", {
            count: data.evacuation.sms_count ?? 0,
            time: time(data.evacuation.sms_sent_at),
          })
        }}
      </p>
      <p v-else-if="smsBusy" class="muted" role="status" data-testid="sms-progress">
        {{ t("app.emergency.sms.progress", { sent: smsCounts.sent ?? 0, total: smsTotal }) }}
      </p>
      <p
        v-else-if="!data.sms_available || smsUnavailable"
        class="flash flash--notice"
        role="status"
        data-testid="sms-unavailable"
      >
        {{ printable ? t("app.emergency.sms.unavailable_print") : t("app.emergency.sms.unavailable") }}
      </p>
      <template v-else>
        <p v-if="smsCounts.failed" class="flash flash--alert" data-testid="sms-failed">
          {{ t("app.emergency.sms.failed", { count: smsCounts.failed }) }}
        </p>
        <label v-if="data.evacuation.drill" class="check">
          <input v-model="smsInDrill" type="checkbox" name="sms_drill" />
          {{
            data.sms_simulated
              ? t("app.emergency.sms.drill_choice_simulated")
              : data.sms_demo_email
                ? t("app.emergency.sms.drill_choice_demo_email")
                : t("app.emergency.sms.drill_choice")
          }}
        </label>
        <HoldButton
          v-if="!data.evacuation.drill || smsInDrill"
          :label="smsCounts.failed ? t('app.emergency.sms.resend') : t('app.emergency.sms.send')"
          :hint="t('app.emergency.hold_hint')"
          @confirm="sendSms"
        />
      </template>
      <p v-if="smsResult" role="status" data-testid="sms-result">{{ smsResult }}</p>
      <ActionFeedback :feedback="fb" at="sms" />
      <section v-if="smsDemoPreview" class="sms-sent-preview" data-testid="sms-sent-preview">
        <h3>{{ t("app.emergency.sms.demo_preview_title") }}</h3>
        <SmsPreview
          :number="smsDemoPreview.recipients"
          :time="smsDemoPreview.time"
          :body="smsDemoPreview.body"
          :note="t('app.notifications.demo_sms.note')"
        />
      </section>
    </div>
    <div v-else-if="data?.site" class="actions" data-testid="trigger">
      <label class="check">
        <input v-model="drill" type="checkbox" name="drill" />
        {{ t("app.emergency.drill_choice") }}
      </label>
      <HoldButton
        :label="drill ? t('app.emergency.start_drill') : t('app.emergency.start_real')"
        :hint="t('app.emergency.hold_hint')"
        @confirm="start"
      />
      <ActionFeedback :feedback="fb" at="start" />
    </div>
    <section v-if="!data?.evacuation && data?.last_ended" class="panel" data-testid="evacuation-report">
      <h3>{{ t("app.emergency.report.title", { time: time(data.last_ended.ended_at) }) }}</h3>
      <LoadFailed v-if="reportError" :error="reportError" @retry="loadReport" />
      <button v-if="!report && !reportError" type="button" class="link" @click="loadReport">
        {{ t("app.emergency.report.show") }}
      </button>
      <template v-else-if="report">
        <p v-if="report.drill" class="tag">{{ t("app.emergency.drill") }}</p>
        <p>
          {{
            t("app.emergency.report.summary", {
              duration: durationLabel(report.duration_s),
              people: report.people ?? "—",
              safe: report.safe ?? "—",
              left: report.left ?? "—",
              missing: report.missing ?? "—",
            })
          }}
        </p>
        <a
          class="button button--small"
          :href="`/app/evacuations/${data.last_ended.public_id}/report.pdf`"
          target="_blank"
          rel="noopener"
          data-action="report-pdf"
          >{{ t("app.emergency.report.pdf") }}</a
        >
      </template>
    </section>
    <!-- Liste gardée (sécurité : c'est peut-être la seule qu'on a) mais marquée périmée, avec la copie hors ligne. -->
    <StaleNotice
      v-if="stale && lastRead && data?.site"
      id="emergency-stale"
      :at="lastRead.at"
      :received-at="lastRead.receivedAt"
      :time-zone="data.site.time_zone"
    >
      {{ t("app.live.emergency_offline") }}
      <a href="/app-emergency-offline.html">{{ t("app.live.emergency_offline_link") }}</a>
    </StaleNotice>
    <div
      v-if="data"
      class="counters"
      :class="{ 'live-stale': stale }"
      data-testid="counters"
      :aria-describedby="stale ? 'emergency-stale' : undefined"
    >
      <p class="counter">
        <strong>{{ data.counts?.total ?? 0 }}</strong
        >{{ t("app.emergency.total") }}
      </p>
      <p v-if="data.evacuation" class="counter counter--safe">
        <strong>{{ data.counts?.safe ?? 0 }}</strong
        >{{ t("app.emergency.safe") }}
      </p>
      <p v-if="data.evacuation" class="counter counter--missing">
        <strong>{{ data.counts?.missing ?? 0 }}</strong
        >{{ t("app.emergency.missing") }}
      </p>
    </div>
    <ScrollRegion
      v-if="data && data.rows.length"
      :label="t('app.emergency.title')"
      :class="{ 'live-stale': stale }"
      :aria-describedby="stale ? 'emergency-stale' : undefined"
    >
      <table class="table" data-testid="emergency-rows">
        <thead>
          <tr>
            <th>{{ t("app.visits.visitors") }}</th>
            <th>{{ t("app.visits.host") }}</th>
            <th>{{ t("app.registry.tenant") }}</th>
            <th>{{ t("app.registry.arrived") }}</th>
            <th v-if="showState">{{ t("app.emergency.state") }}</th>
          </tr>
        </thead>
        <tbody>
          <tr
            v-for="(row, index) in data.rows"
            :key="row.check_in_id ?? `${row.tenant}-${index}`"
            :data-tenant="row.tenant"
          >
            <td>
              {{ row.visitor }}<span v-if="row.company" class="muted"> ({{ row.company }})</span>
              <span v-if="row.phone_masked" class="cell-sub" data-testid="emergency-phone">{{
                t(`app.visits.phone_${row.phone_source}`, { number: row.phone_masked })
              }}</span>
              <span v-if="row.people > 1" class="tag">{{
                t("app.visits.participants", { count: row.people }, row.people)
              }}</span>
              <span v-if="row.badge_number" class="tag" data-testid="emergency-badge-number">{{
                t("app.badges.number_tag", { number: row.badge_number })
              }}</span>
            </td>
            <td>{{ row.employee ? t("app.emergency.employee") : row.host }}</td>
            <td>{{ row.tenant }}</td>
            <!-- Employé déclaré (lot A) : aucune heure d'arrivée, « déclaré sur le site » (même texte que le PDF). -->
            <td>{{ row.arrived_at ? time(row.arrived_at) : t("app.emergency.declared") }}</td>
            <td v-if="showState">
              <span v-if="row.mark">{{
                t("app.emergency.safe_at", { point: row.mark.point_name ?? row.mark.point })
              }}</span>
              <span v-else-if="row.left_at">{{
                t("app.emergency.left_at", { time: time(row.left_at) })
              }}</span>
              <span v-else-if="data.evacuation" class="error">{{ t("app.emergency.not_found") }}</span>
            </td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
    <p v-else-if="data && !loadError" class="muted">{{ t("app.presence.none") }}</p>
  </section>
</template>
