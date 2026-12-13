<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { formatInAppZone, formatWallDate } from "@/lib/datetime";
import { api, errorMessage } from "@/lib/api";
import type { IntegrationsState } from "@/app/types";
import { wallClockInZone } from "@/lib/zoned";
import LoadFailed from "@/components/LoadFailed.vue";
import { sessionBadgeMode } from "@/app/stores/session";
// État des intégrations (INT-01 à 07) : adaptateur de chaque domaine et simulation ou système réel. Jamais de faux
// « connecté » : une simulation est toujours dite telle, même quand le connecteur réel vise le simulateur fourni.
const { t, te, locale } = useI18n();
// Libellé humain de l'adaptateur et du mode (refonte visuelle du 27/11, point 12) : jamais la clé technique (« fake »,
// « smtp », « none »…) ; un adaptateur ou un mode inconnu (connecteur plus récent que cette interface) a un libellé
// générique traduit.
type Row = IntegrationsState["integrations"][number];
function adapterLabel(domain: string, adapter: string): string {
  const key = `app.integrations.adapters.${domain}.${adapter}`;
  return te(key) ? t(key) : t("app.integrations.adapters.unknown");
}
function rowAdapter(item: Row): string {
  const label = adapterLabel(item.domain, item.adapter);
  // Connecteur réel pointé sur le simulateur fourni (« exos-simulator ») : dit tel quel.
  return item.label?.endsWith("-simulator") ? t("app.integrations.adapters.simulator", { label }) : label;
}
function modeLabel(mode: string): string {
  const key = `app.integrations.modes.${mode}`;
  return te(key) ? t(key) : t("app.integrations.modes.unknown");
}
// V2-13 : hors mode « Badge Exos » de l'entité, aucun écran du contrôle d'accès (ligne, activité, panne
// simulée) ; une alerte de badge Exos encore en file (réglage changé depuis) reste montrée, jamais cachée.
const exos = computed(() => sessionBadgeMode() === "exos");
const shownIntegrations = computed(() =>
  (state.value?.integrations ?? []).filter((item) => exos.value || item.domain !== "access_control"),
);
const shownOutageDomains = computed(() => outageDomains.filter((d) => exos.value || d !== "access_control"));
const state = ref<IntegrationsState | null>(null);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
function when(iso: string | null) {
  return iso
    ? formatInAppZone(iso, locale.value, { dateStyle: "medium", timeStyle: "short" })
    : t("app.integrations.never");
}
// Invitation Outlook SIMULÉE (VIS-15, INT-11), instance de démonstration seulement : l'administrateur en est
// l'organisateur ; la proposition « non authentifiée » arrive dans ses Visites (audit neutre du 26/11).
// Date et heure saisies séparément, dans le fuseau du site (même motif que VisitNew.vue).
const invitation = reactive({ subject: "", date: "", time: "10:00", duration_min: 60, name: "", email: "" });
// Relecture de la date et de l'heure saisies, écrites dans la langue de l'interface (le champ natif suit, lui, la
// langue du navigateur) : heure murale du site, sans conversion.
const invitationWhen = computed(() => {
  const [y, m, d] = invitation.date.split("-").map(Number);
  const [hh, mm] = invitation.time.split(":").map(Number);
  if (!y || !m || !d || Number.isNaN(hh) || Number.isNaN(mm)) return null;
  return formatWallDate(
    invitation.date,
    locale.value,
    { dateStyle: "full", timeStyle: "short" },
    invitation.time,
  );
});
const invitationNotice = ref<string | null>(null);
const invitationError = ref<string | null>(null);
async function sendInvitation() {
  invitationNotice.value = null;
  invitationError.value = null;
  try {
    await api("/app/admin/demo_invitations", {
      method: "POST",
      body: JSON.stringify({
        invitation: {
          subject: invitation.subject,
          starts_at: `${invitation.date}T${invitation.time}`,
          duration_min: invitation.duration_min,
          guests: [{ name: invitation.name, email: invitation.email }],
        },
      }),
    });
    invitationNotice.value = t("app.integrations.demo_invitation.sent");
  } catch (e) {
    invitationError.value = errorMessage(
      e,
      t("app.integrations.demo_invitation.invalid"),
      t("app.forbidden"),
    );
  }
}
// Lendemain dans le fuseau du site (jamais celui du poste).
function tomorrowIn(zone: string | null | undefined): string {
  try {
    return wallClockInZone(new Date(Date.now() + 86_400_000).toISOString(), zone || "UTC").date;
  } catch {
    return new Date(Date.now() + 86_400_000).toISOString().slice(0, 10);
  }
}
async function load() {
  try {
    state.value = await api<IntegrationsState>("/app/admin/integrations");
    if (!invitation.date) invitation.date = tomorrowIn(state.value.demo_invitation_zone);
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
// Panne SIMULÉE (INT-02, INT-03 ; démonstration seulement) : le contrôle d'accès simulé ou la messagerie de l'entité
// répond « injoignable » ; « Rétablir » relance aussitôt la file de reprise des badges.
const outageDomains = ["access_control", "messaging"] as const;
const outageNotice = ref<string | null>(null);
const outageError = ref<string | null>(null);
// Après « Rétablir » (tour du CDC du 28/11, lot B, B3) : les badges remis en file partent en job, l'état relu tout de
// suite les comptait encore « en file de reprise » (compteur périmé). L'écran dit « en cours d'émission » et relit l'état
// toutes les 2 s (30 s au plus) jusqu'à ce que la file soit vide ; au-delà, il redit simplement la file de reprise.
const RESUME_POLL_MS = 2000;
const RESUME_POLL_MAX = 15;
const resuming = ref<number | null>(null);
let resumeTimer: ReturnType<typeof setTimeout> | null = null;
function stopResumePoll() {
  if (resumeTimer) clearTimeout(resumeTimer);
  resumeTimer = null;
}
function pollResume(count: number, left: number) {
  stopResumePoll();
  resumeTimer = setTimeout(async () => {
    await load();
    if ((state.value?.access_control.failing ?? 0) === 0) {
      resuming.value = null;
      outageNotice.value = t("app.integrations.demo_outage.resumed_done", { count }, count);
    } else if (left > 1) pollResume(count, left - 1);
    else resuming.value = null;
  }, RESUME_POLL_MS);
}
async function setOutage(domain: (typeof outageDomains)[number], down: boolean) {
  outageNotice.value = null;
  outageError.value = null;
  stopResumePoll();
  resuming.value = null;
  const heldEmails = state.value?.demo_queued_emails ?? 0;
  try {
    const result = await api<{ resumed: number }>("/app/admin/demo_outage", {
      method: "PATCH",
      body: JSON.stringify({ domain, down }),
    });
    // Messages du domaine en panne : e-mails pour la messagerie (retenus, repartent dans les 30 s : NotificationDeliveryJob),
    // badges pour le contrôle d'accès.
    const messaging = domain === "messaging";
    outageNotice.value = down
      ? t(`app.integrations.demo_outage.started${messaging ? "_messaging" : ""}`)
      : messaging
        ? t("app.integrations.demo_outage.resumed_messaging", { count: heldEmails })
        : t("app.integrations.demo_outage.resumed", { count: result.resumed });
    if (!down && domain === "access_control" && result.resumed > 0) resuming.value = result.resumed;
    await load();
    if (resuming.value !== null) pollResume(resuming.value, RESUME_POLL_MAX);
  } catch (e) {
    outageError.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
// Activité du contrôle d'accès : réelle d'abord ; sans activité réelle, la simulée, dite « (simulation) » (B3).
const accessActivity = computed(() => {
  const activity = state.value?.access_control;
  if (!activity) return "";
  const real = activity.last_real_issue_at || activity.last_real_revoke_at;
  const simulated = activity.last_simulated_issue_at || activity.last_simulated_revoke_at;
  if (!real && simulated)
    return t("app.integrations.access_control_activity_simulated", {
      issued: when(activity.last_simulated_issue_at ?? null),
      revoked: when(activity.last_simulated_revoke_at ?? null),
    });
  return t("app.integrations.access_control_activity", {
    issued: when(activity.last_real_issue_at),
    revoked: when(activity.last_real_revoke_at),
  });
});
onMounted(load);
onBeforeUnmount(stopResumePoll);
</script>
<template>
  <section class="panel" data-testid="integrations">
    <h1>{{ t("app.integrations.title") }}</h1>
    <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <table v-if="state" class="table">
      <thead>
        <tr>
          <th>{{ t("app.integrations.domain") }}</th>
          <th>{{ t("app.integrations.adapter") }}</th>
          <th>{{ t("app.integrations.mode") }}</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="item in shownIntegrations" :key="item.domain" :data-domain="item.domain">
          <td>{{ t(`app.integrations.domains.${item.domain}`) }}</td>
          <td>
            {{ rowAdapter(item) }}
            <span v-if="item.account" class="muted" data-testid="sms-account">
              ({{ t(`app.integrations.account.${item.account}`) }})
            </span>
          </td>
          <td :data-mode="item.mode">
            <span :class="{ error: item.mode === 'misconfigured' || item.mode === 'unverified' }">{{
              modeLabel(item.mode)
            }}</span>
          </td>
        </tr>
      </tbody>
    </table>
    <p v-if="state && (exos || state.access_control.alerts)" data-testid="access-control-activity">
      {{ accessActivity }}
      <span v-if="state.access_control.alerts" class="tag error">{{
        t("app.integrations.badge_alerts", { count: state.access_control.alerts })
      }}</span>
    </p>
    <section v-if="state" data-testid="resilience" aria-labelledby="resilience-title">
      <h3 id="resilience-title">{{ t("app.integrations.resilience.title") }}</h3>
      <ul>
        <li data-testid="rescue-accounts">
          <!-- Une ligne de texte, pas une pastille. -->
          <span v-if="state.resilience.rescue_accounts">{{
            t("app.integrations.resilience.rescue_accounts", { count: state.resilience.rescue_accounts })
          }}</span>
          <span v-else class="tag error">{{ t("app.integrations.resilience.no_rescue_account") }}</span>
        </li>
        <li data-testid="messaging-fallback">
          {{
            state.resilience.messaging_fallback
              ? t("app.integrations.resilience.messaging_fallback", {
                  adapter: adapterLabel("messaging", state.resilience.messaging_fallback),
                })
              : t("app.integrations.resilience.no_messaging_fallback")
          }}
        </li>
        <li v-if="state.resilience.smtp_auth.state === 'misconfigured'" data-testid="smtp-auth">
          <span class="tag error">{{
            t("app.integrations.resilience.smtp_misconfigured", {
              at: when(state.resilience.smtp_auth.last_refused_at),
            })
          }}</span>
        </li>
        <li data-testid="directory-mirror">
          {{
            t("app.integrations.resilience.directory_mirror", {
              at: when(state.resilience.directory_mirror_synced_at),
            })
          }}
        </li>
      </ul>
    </section>
    <section v-if="state?.demo_outages" data-testid="demo-outage" aria-labelledby="demo-outage-title">
      <h3 id="demo-outage-title">{{ t("app.integrations.demo_outage.title") }}</h3>
      <p class="muted">{{ t("app.integrations.demo_outage.hint") }}</p>
      <ul>
        <li v-for="domain in shownOutageDomains" :key="domain" :data-outage="domain">
          {{ t(`app.integrations.demo_outage.${domain}`) }} :
          <span
            class="tag"
            :class="{ error: state.demo_outages[domain] }"
            :data-down="state.demo_outages[domain] ? 'true' : 'false'"
            >{{
              state.demo_outages[domain]
                ? t("app.integrations.demo_outage.down")
                : t("app.integrations.demo_outage.up")
            }}</span
          >
          <span v-if="domain === 'access_control'" class="muted" data-testid="badges-queued">
            {{
              resuming !== null && state.access_control.failing > 0
                ? t("app.integrations.demo_outage.badges_resuming", { count: state.access_control.failing })
                : t("app.integrations.demo_outage.badges_queued", { count: state.access_control.failing })
            }}
          </span>
          <span v-else class="muted" data-testid="emails-queued">
            {{ t("app.integrations.demo_outage.emails_queued", { count: state.demo_queued_emails ?? 0 }) }}
          </span>
          <button
            v-if="state.demo_outages[domain]"
            type="button"
            class="button button--small"
            :data-action="`restore-${domain}`"
            @click="setOutage(domain, false)"
          >
            {{ t("app.integrations.demo_outage.end") }}
          </button>
          <button
            v-else
            type="button"
            class="button button--small button--danger"
            :data-action="`outage-${domain}`"
            @click="setOutage(domain, true)"
          >
            {{ t("app.integrations.demo_outage.start") }}
          </button>
        </li>
      </ul>
      <p v-if="outageNotice" role="status" class="flash flash--notice" data-testid="demo-outage-notice">
        {{ outageNotice }}
      </p>
      <p v-if="outageError" role="alert" class="flash flash--alert">{{ outageError }}</p>
    </section>
    <section v-if="state?.demo" data-testid="demo-invitation" aria-labelledby="demo-invitation-title">
      <h3 id="demo-invitation-title">{{ t("app.integrations.demo_invitation.title") }}</h3>
      <p class="muted">{{ t("app.integrations.demo_invitation.hint") }}</p>
      <form class="form demo-invitation-form" @submit.prevent="sendInvitation">
        <div class="field">
          <label for="demo-inv-subject">{{ t("app.integrations.demo_invitation.subject") }}</label>
          <input id="demo-inv-subject" v-model="invitation.subject" required maxlength="150" />
        </div>
        <div class="demo-invitation-when">
          <div class="field">
            <label for="demo-inv-date">{{ t("app.integrations.demo_invitation.date") }}</label>
            <input id="demo-inv-date" v-model="invitation.date" type="date" required />
          </div>
          <div class="field">
            <label for="demo-inv-time">{{
              t("app.integrations.demo_invitation.time", { zone: state.demo_invitation_zone ?? "" })
            }}</label>
            <input id="demo-inv-time" v-model="invitation.time" type="time" required />
          </div>
          <div class="field">
            <label for="demo-inv-duration">{{ t("app.integrations.demo_invitation.duration") }}</label>
            <input
              id="demo-inv-duration"
              v-model.number="invitation.duration_min"
              type="number"
              min="15"
              max="600"
              required
            />
          </div>
        </div>
        <p v-if="invitationWhen" class="muted" data-testid="demo-invitation-when">
          {{
            t("app.integrations.demo_invitation.when", {
              when: invitationWhen,
              zone: state.demo_invitation_zone ?? "",
            })
          }}
        </p>
        <div class="field">
          <label for="demo-inv-name">{{ t("app.integrations.demo_invitation.guest_name") }}</label>
          <input id="demo-inv-name" v-model="invitation.name" required autocomplete="off" />
        </div>
        <div class="field">
          <label for="demo-inv-email">{{ t("app.integrations.demo_invitation.guest_email") }}</label>
          <input id="demo-inv-email" v-model="invitation.email" type="email" required autocomplete="off" />
        </div>
        <div class="actions-row">
          <button type="submit" class="button">{{ t("app.integrations.demo_invitation.send") }}</button>
          <p
            v-if="invitationNotice"
            role="status"
            class="flash flash--notice"
            data-testid="demo-invitation-sent"
          >
            {{ invitationNotice }}
          </p>
          <p v-if="invitationError" role="alert" class="flash flash--alert">{{ invitationError }}</p>
        </div>
      </form>
    </section>
  </section>
</template>
<style scoped>
/* Invitation simulée : date, heure et durée côte à côte quand la largeur le permet, l'une sous l'autre sur téléphone. */
.demo-invitation-form {
  max-width: 40rem;
}
.demo-invitation-when {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(11rem, 1fr));
  gap: 0 16px;
}
.demo-invitation-form .actions-row {
  align-items: center;
}
.demo-invitation-form .actions-row .flash {
  margin: 0;
}
</style>
