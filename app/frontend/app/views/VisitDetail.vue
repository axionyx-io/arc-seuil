<script setup lang="ts">
import { computed, onMounted, reactive, ref, watch } from "vue";
import StatusBadge from "@/components/StatusBadge.vue";
import { useI18n } from "vue-i18n";
import { useRoute } from "vue-router";
import { api } from "@/lib/api";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import { formatInZone } from "@/lib/datetime";
import { isPastDay, pastDayLabel, refusedAsPast, serverClock, type ServerClock } from "@/lib/past_day";
import VisitHostPicker from "@/app/components/VisitHostPicker.vue";
import type { HostRow, VisitDetail, VisitorLinkIssued, VisitorLinkPurpose } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
import FocusPanel from "@/app/components/FocusPanel.vue";
import BadgeNumberField from "@/app/components/BadgeNumberField.vue";
// Détail d'une visite au back-office (VIS-08, NOT-02) : modifier la date, l'heure, la durée, le motif ou l'hôte
// (réception), annuler, renvoyer l'invitation ; pour une série, « cette visite » ou « celle-ci et les suivantes ».
// Mêmes droits et mêmes limites de débit que l'API (PATCH/DELETE /app/visits/:id, POST …/invitation).
// Lien du visiteur : créé à la demande (POST …/visitor_link), à copier ou ouvrir ; chaque
// création révoque le lien précédent de même finalité pour ce visiteur, ce que le panneau dit.
const { t, locale } = useI18n();
const route = useRoute();
// Toujours la visite de l'adresse en cours, jamais celle de l'ouverture (audit neutre du 26/11).
const id = computed(() => String(route.params.id));
const visit = ref<VisitDetail | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer » (fiche introuvable : son message).
const loadError = ref<unknown>(null);
const fields = ref<Record<string, string>>({});
const busy = ref(false);
const form = reactive({ date: "", time: "", duration_min: 60, purpose: "", host: "", scope: "this" });
const hostName = ref("");
// ADM-13 : langue de chaque visiteur, gardée avec la modification (et mémorisée sur son contact).
const languages = ref<Record<string, string>>({});
// Jour passé (Axionyx 09/12 08:42Z, 08:46Z et 08:53Z) : seulement si la DATE change vers un jour passé du site (une
// visite déjà passée dont on corrige le motif n'avertit pas), d'après l'heure du serveur (lib/past_day). La fiche dit ce
// que dira le serveur (tp-m1) : au-delà de sa tolérance (past_tolerance_min), il REFUSE (« ne peut pas être déplacée
// dans le passé ») ; en deçà, il accepte et dira « datée d'un jour déjà passé ».
const clock = ref<ServerClock | null>(null);
const loadedDate = ref("");
const pastDate = computed(() => {
  const v = visit.value;
  if (!v || form.date === loadedDate.value || !isPastDay(form.date, v.time_zone, clock.value)) return null;
  const date = pastDayLabel(form.date, locale.value);
  return refusedAsPast(form.date, form.time, v.time_zone, clock.value, v.past_tolerance_min ?? 60)
    ? { key: "refused", text: t("app.visits.past_move", { date }) }
    : { key: "accepted", text: t("app.visits.saved_past", { date }) };
});
const cancelScope = ref("this");
const confirmCancel = ref(false);
function fill(data: VisitDetail) {
  visit.value = data;
  // L'heure est servie dans le fuseau du site (« 2026-11-02T10:00:00+01:00 ») : on la reprend telle quelle.
  form.date = data.scheduled_at.slice(0, 10);
  form.time = data.scheduled_at.slice(11, 16);
  loadedDate.value = form.date;
  clock.value = serverClock(data.server_time);
  form.duration_min = data.duration_min;
  form.purpose = data.purpose ?? "";
  form.host = "";
  hostName.value = data.host;
  languages.value = Object.fromEntries((data.languages ?? []).map((l) => [l.participation, l.locale]));
}
async function load() {
  try {
    fill((await api<{ visit: VisitDetail }>(`/app/visits/${encodeURIComponent(id.value)}`)).visit);
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
function pickHost(host: HostRow) {
  form.host = host.login;
  hostName.value = host.name ?? host.login;
}
// Retour à côté du bouton cliqué (« Renvoyer l'invitation » répondait en haut de la page,
// hors de vue) ; les erreurs par champ restent sous leur champ.
const fb = useActionFeedback();
async function run(key: string, action: () => Promise<string>) {
  busy.value = true;
  fields.value = {};
  fb.clear();
  try {
    fb.ok(key, await action());
  } catch (e) {
    const payload = (e as { payload?: { fields?: Record<string, string> } }).payload;
    fields.value = payload?.fields ?? {};
    fb.fail(key, e, t("common.not_found"));
  } finally {
    busy.value = false;
  }
}
// Geste relecture2 09:20Z : le refus du serveur sur la date ou l'heure (« ne peut pas être déplacée
// dans le passé ») restait affiché après correction jusqu'au prochain envoi. Il part dès que la date ou l'heure change,
// sous le champ comme à côté du bouton ; l'avertissement d'avance (pastDate) est recalculé, lui, à chaque saisie.
watch([() => form.date, () => form.time], () => {
  if (!fields.value.scheduled_at) return;
  fields.value = Object.fromEntries(
    Object.entries(fields.value).filter(([field]) => field !== "scheduled_at"),
  );
  fb.clear();
});
const save = () =>
  run("save", async () => {
    const result = await api<{
      visit: VisitDetail;
      changed: number;
      notified: boolean;
      languages_changed?: number;
      approval_notice?: string;
      scheduled_in_past?: boolean;
    }>(`/app/visits/${encodeURIComponent(id.value)}`, {
      method: "PATCH",
      body: JSON.stringify({
        scope: form.scope,
        visit: {
          scheduled_at: `${form.date} ${form.time}`,
          duration_min: form.duration_min,
          purpose: form.purpose,
          host: form.host || undefined,
        },
        locales: languages.value,
      }),
    });
    fill(result.visit);
    if (result.changed === 0)
      return result.languages_changed
        ? t("app.visits.detail.languages_saved")
        : t("app.visits.detail.unchanged");
    const done = result.notified ? t("app.visits.detail.updated") : t("app.visits.detail.updated_silent");
    // Déplacée vers un jour passé (le serveur en juge) ; remise en attente sans approbateur joignable.
    const past = result.scheduled_in_past
      ? t("app.visits.saved_past", { date: pastDayLabel(loadedDate.value, locale.value) })
      : null;
    return [done, past, result.approval_notice].filter(Boolean).join(" ");
  });
const cancel = () =>
  run("cancel", async () => {
    const result = await api<{ visit: VisitDetail; notified: boolean }>(
      `/app/visits/${encodeURIComponent(id.value)}?scope=${cancelScope.value}`,
      { method: "DELETE" },
    );
    fill(result.visit);
    confirmCancel.value = false;
    return result.notified ? t("app.visits.detail.cancelled") : t("app.visits.detail.cancelled_silent");
  });
const resend = () =>
  run("resend", async () => {
    const result = await api<{ sent: number }>(`/app/visits/${encodeURIComponent(id.value)}/invitation`, {
      method: "POST",
    });
    return t("app.visits.detail.resent", { count: result.sent });
  });
// Lien du visiteur : « Copier » et « Ouvrir » redonnent le lien en
// cours (celui de l'e-mail compris, rien n'est cassé) ; « Nouveau lien » annule l'ancien, après confirmation. Le lien
// n'est jamais gardé au-delà du panneau (ni stockage, ni adresse de la page).
const issued = ref<(VisitorLinkIssued & { name: string }) | null>(null);
const copied = ref(false);
type LinkAction = "copy" | "open" | "renew";
async function fetchLink(participation: string, purpose: VisitorLinkPurpose, action: LinkAction) {
  return api<VisitorLinkIssued>(`/app/visits/${encodeURIComponent(id.value)}/visitor_link`, {
    method: "POST",
    body: JSON.stringify({
      participation,
      purpose,
      mode: action === "open" ? "open" : "copy",
      renew: action === "renew",
    }),
  });
}
async function writeClipboard(url: string) {
  try {
    await navigator.clipboard.writeText(url);
    copied.value = true;
  } catch {
    copied.value = false; // presse-papiers refusé : le lien reste sélectionnable dans le champ
  }
}
// « Ouvrir » fait agir l'accueil au nom du visiteur : confirmation explicite qui
// le nomme, AVANT toute ouverture et tout appel ; Annuler ou Échap n'ouvrent rien et rien n'est journalisé. Le serveur
// trace l'ouverture confirmée (visit_link.shown, mode open, compte de l'acteur).
const pendingOpen = ref<{ participation: string; name: string; purpose: VisitorLinkPurpose } | null>(null);
function askOpen(participation: string, name: string, purpose: VisitorLinkPurpose) {
  pendingOpen.value = { participation, name, purpose };
}
function confirmOpen() {
  const pending = pendingOpen.value;
  pendingOpen.value = null;
  if (pending) void linkAction(pending.participation, pending.name, pending.purpose, "open");
}
function linkAction(participation: string, name: string, purpose: VisitorLinkPurpose, action: LinkAction) {
  if (action === "renew" && !window.confirm(t("app.visits.detail.link_renew_confirm", { name }))) return;
  // Fenêtre ouverte AVANT l'appel (sinon bloquée comme fenêtre surgissante), puis dirigée vers le lien.
  const target = action === "open" ? window.open("", "_blank") : null;
  if (target) target.opener = null;
  return run(`link:${participation}:${purpose}`, async () => {
    try {
      const result = await fetchLink(participation, purpose, action);
      issued.value = { ...result, name };
      copied.value = false;
      if (target) target.location.href = result.url;
      else await writeClipboard(result.url);
      if (action === "renew") return t("app.visits.detail.link_renewed", { name });
      return t(result.reused ? "app.visits.detail.link_reused" : "app.visits.detail.link_created", { name });
    } catch (e) {
      target?.close();
      throw e;
    }
  });
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="visit-detail">
    <div class="panel__head">
      <h2>{{ t("app.visits.detail.title") }}</h2>
      <RouterLink class="link" to="/visits">{{ t("app.visits.detail.back") }}</RouterLink>
    </div>
    <LoadFailed v-if="loadError" :error="loadError" not-found @retry="load" />
    <template v-if="visit">
      <dl class="facts">
        <dt>{{ t("app.visits.when") }}</dt>
        <dd data-testid="when">{{ formatInZone(visit.scheduled_at, locale, visit.time_zone, "long") }}</dd>
        <dt>{{ t("app.visits.status") }}</dt>
        <dd data-testid="status"><StatusBadge :status="visit.status" :late="visit.late" /></dd>
        <dt>{{ t("app.visits.host") }}</dt>
        <dd>{{ visit.host }}</dd>
        <dt>{{ t("app.visits.site") }}</dt>
        <dd>{{ visit.site }}</dd>
        <dt>{{ t("app.visits.visitors") }}</dt>
        <dd>
          <span v-for="(visitor, i) in visit.visitors" :key="i"
            >{{ visitor.name }}<span v-if="visitor.company" class="muted"> ({{ visitor.company }})</span
            ><span v-if="visitor.phone_masked" class="muted" data-testid="visit-phone">
              — {{ t(`app.visits.phone_${visitor.phone_source}`, { number: visitor.phone_masked }) }}</span
            ><span v-if="visitor.status === 'cancelled'" class="tag">{{
              t("app.visits.statuses.cancelled")
            }}</span
            ><span v-if="i < visit.visitors.length - 1">, </span></span
          >
        </dd>
      </dl>
      <!-- V2-13 : numéro du badge remis par l'accueil à chaque visiteur présent (mode « numéro »). -->
      <section v-if="visit.badges?.length" data-testid="visit-badges">
        <h3>{{ t("app.badges.title") }}</h3>
        <div v-for="row in visit.badges" :key="row.check_in_id" class="field">
          <strong>{{ row.name }}</strong>
          <BadgeNumberField
            :check-in-id="row.check_in_id"
            :number="row.badge_number"
            :name="row.name"
            @saved="(n) => (row.badge_number = n)"
          />
        </div>
      </section>
      <section v-if="visit.questionnaires?.length" data-testid="questionnaires">
        <h3>{{ t("app.visits.detail.questionnaire") }}</h3>
        <div v-for="(q, i) in visit.questionnaires" :key="i" class="panel">
          <strong>{{ q.visitor }}</strong>
          <p class="muted">
            {{
              q.submitted_at
                ? t("app.visits.detail.questionnaire_submitted", {
                    date: formatInZone(q.submitted_at, locale, visit.time_zone, "long"),
                  })
                : t("app.visits.detail.questionnaire_pending")
            }}
          </p>
          <dl v-if="q.answers.length">
            <template v-for="answer in q.answers" :key="answer.label">
              <dt>{{ answer.label }}</dt>
              <dd>{{ answer.value === true ? "✓" : answer.value === false ? "—" : answer.value }}</dd>
            </template>
          </dl>
          <ul v-if="q.documents.length">
            <li v-for="doc in q.documents" :key="doc.id">
              {{ doc.label }}
              <a
                :href="`/app/visits/${visit.public_id}/documents/${doc.id}`"
                class="link"
                data-testid="document-download"
                >{{ t("app.visits.detail.document_download") }}</a
              >
            </li>
          </ul>
        </div>
      </section>
      <form v-if="visit.can_change" class="form" data-testid="visit-edit" @submit.prevent="save">
        <h3>{{ t("app.visits.detail.edit") }}</h3>
        <div class="field">
          <label for="edit-date">{{ t("app.visits.date") }}</label>
          <input
            id="edit-date"
            v-model="form.date"
            type="date"
            required
            :aria-describedby="pastDate ? 'edit-past-date' : undefined"
          />
          <p
            v-if="pastDate"
            id="edit-past-date"
            class="flash flash--warning"
            role="status"
            data-testid="visit-past-date"
            :data-past="pastDate.key"
          >
            {{ pastDate.text }}
          </p>
        </div>
        <div class="field">
          <label for="edit-time">{{ t("app.visits.time", { zone: visit.time_zone }) }}</label>
          <input id="edit-time" v-model="form.time" type="time" required />
          <p v-if="fields.scheduled_at" class="flash flash--alert">{{ fields.scheduled_at }}</p>
        </div>
        <div class="field">
          <label for="edit-duration">{{ t("app.visits.duration") }}</label>
          <input
            id="edit-duration"
            v-model.number="form.duration_min"
            type="number"
            min="5"
            max="1440"
            step="5"
          />
          <p v-if="fields.duration_min" class="flash flash--alert">{{ fields.duration_min }}</p>
        </div>
        <div class="field">
          <label for="edit-purpose">{{ t("app.visits.purpose") }}</label>
          <input id="edit-purpose" v-model="form.purpose" maxlength="500" />
        </div>
        <fieldset v-if="visit.host_choice">
          <legend>{{ t("app.visits.host") }}</legend>
          <p data-testid="host-chosen">{{ hostName }}</p>
          <VisitHostPicker input-id="edit-host" @pick="pickHost" />
          <p v-if="fields.host" class="flash flash--alert">{{ fields.host }}</p>
        </fieldset>
        <fieldset v-if="visit.languages?.length && visit.locales?.length" data-testid="edit-languages">
          <legend>{{ t("app.visits.detail.languages") }}</legend>
          <div v-for="row in visit.languages" :key="row.participation" class="field">
            <label :for="`edit-locale-${row.participation}`">{{ row.name }}</label>
            <select :id="`edit-locale-${row.participation}`" v-model="languages[row.participation]">
              <option v-for="code in visit.locales" :key="code" :value="code">
                {{ t(`app.visits.locale_names.${code}`) }}
              </option>
            </select>
          </div>
          <p class="muted">{{ t("app.visits.visitor_locale_hint") }}</p>
        </fieldset>
        <fieldset v-if="visit.series">
          <legend>{{ t("app.visits.detail.scope") }}</legend>
          <label class="check"
            ><input v-model="form.scope" type="radio" value="this" />
            {{ t("app.visits.detail.scope_this") }}</label
          >
          <label class="check"
            ><input v-model="form.scope" type="radio" value="following" />
            {{ t("app.visits.detail.scope_following") }}</label
          >
        </fieldset>
        <button type="submit" class="button" :disabled="busy">{{ t("app.visits.detail.save") }}</button>
        <ActionFeedback :feedback="fb" at="save" />
      </form>
      <div v-if="visit.can_invite" class="form">
        <button
          type="button"
          class="button button--small"
          data-action="resend"
          :disabled="busy"
          @click="resend"
        >
          {{ t("app.visits.detail.resend") }}
        </button>
        <ActionFeedback :feedback="fb" at="resend" />
      </div>
      <section v-if="visit.visitor_links?.length" class="form" data-testid="visitor-links">
        <h3>{{ t("app.visits.detail.links_title") }}</h3>
        <p class="muted">{{ t("app.visits.detail.links_intro") }}</p>
        <div v-for="row in visit.visitor_links" :key="row.participation" class="form">
          <strong>{{ row.name }}</strong>
          <div
            v-for="purpose in row.purposes"
            :key="purpose"
            class="actions"
            :data-purpose="purpose"
            data-testid="visitor-link-row"
          >
            <span>{{ t(`app.visits.detail.link_purposes.${purpose}`) }}</span>
            <button
              type="button"
              class="button button--small"
              data-action="copy"
              :disabled="busy"
              @click="linkAction(row.participation, row.name, purpose, 'copy')"
            >
              {{ t("app.visits.detail.link_copy") }}
            </button>
            <button
              type="button"
              class="button button--small button--ghost"
              data-action="open"
              :disabled="busy"
              @click="askOpen(row.participation, row.name, purpose)"
            >
              {{ t("app.visits.detail.link_open") }}
            </button>
            <button
              type="button"
              class="link"
              data-action="renew"
              :disabled="busy"
              @click="linkAction(row.participation, row.name, purpose, 'renew')"
            >
              {{ t("app.visits.detail.link_renew") }}
            </button>
            <ActionFeedback :feedback="fb" :at="`link:${row.participation}:${purpose}`" />
          </div>
        </div>
      </section>
      <FocusPanel
        v-if="pendingOpen"
        :title="t('app.visits.detail.link_open_title')"
        testid="visitor-link-open-confirm"
        @cancel="pendingOpen = null"
      >
        <p>{{ t("app.visits.detail.link_open_confirm", { name: pendingOpen.name }) }}</p>
        <div class="actions">
          <button type="button" class="button" data-action="confirm-open" @click="confirmOpen">
            {{ t("app.visits.detail.link_open_go") }}
          </button>
          <button type="button" class="button button--ghost" @click="pendingOpen = null">
            {{ t("app.visits.detail.link_open_cancel") }}
          </button>
        </div>
      </FocusPanel>
      <FocusPanel
        v-if="issued"
        :title="t('app.visits.detail.link_title', { name: issued.name })"
        testid="visitor-link-issued"
        @cancel="issued = null"
      >
        <p>
          {{
            t("app.visits.detail.link_valid", {
              purpose: t(`app.visits.detail.link_purposes.${issued.purpose}`),
              date: formatInZone(issued.expires_at, locale, visit.time_zone, "long"),
            })
          }}
        </p>
        <p class="muted">
          {{ t(issued.renewed ? "app.visits.detail.link_revokes" : "app.visits.detail.link_kept") }}
        </p>
        <div class="field">
          <label for="visitor-link-value">{{ t("app.visits.detail.link_label") }}</label>
          <input
            id="visitor-link-value"
            :value="issued.url"
            readonly
            data-testid="visitor-link-value"
            @focus="($event.target as HTMLInputElement).select()"
          />
        </div>
        <div class="actions">
          <span v-if="copied" role="status" class="muted">{{ t("app.visits.detail.link_copied") }}</span>
          <button type="button" class="link" @click="issued = null">
            {{ t("app.visits.detail.link_done") }}
          </button>
        </div>
      </FocusPanel>
      <form v-if="visit.can_change" class="form" data-testid="visit-cancel" @submit.prevent="cancel">
        <h3>{{ t("app.visits.detail.cancel_title") }}</h3>
        <fieldset v-if="visit.series">
          <legend>{{ t("app.visits.detail.scope") }}</legend>
          <label class="check"
            ><input v-model="cancelScope" type="radio" value="this" />
            {{ t("app.visits.detail.scope_this") }}</label
          >
          <label class="check"
            ><input v-model="cancelScope" type="radio" value="following" />
            {{ t("app.visits.detail.scope_following") }}</label
          >
        </fieldset>
        <label class="check"
          ><input v-model="confirmCancel" type="checkbox" />
          {{ t("app.visits.detail.cancel_confirm") }}</label
        >
        <button type="submit" class="button button--danger" :disabled="!confirmCancel || busy">
          {{ t("app.visits.detail.cancel") }}
        </button>
        <ActionFeedback :feedback="fb" at="cancel" />
      </form>
    </template>
  </section>
</template>
