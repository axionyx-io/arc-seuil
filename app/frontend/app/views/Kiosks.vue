<script setup lang="ts">
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import StaleNotice from "@/app/components/StaleNotice.vue";
import { computed, onBeforeUnmount, onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { useSessionStore } from "@/app/stores/session";
import { formatInZone } from "@/lib/datetime";
import type { KioskRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
import FocusPanel from "@/app/components/FocusPanel.vue";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";

// Kiosques de l'entité (ADM-11) : enregistrement sur un site, statut (en ligne, hors ligne depuis, révoqué) actualisé
// toutes les 30 s, code d'activation à usage unique, révocation, nom et imprimante.
const { t, locale } = useI18n();
const session = useSessionStore();
const manage = session.can("settings.manage");
const kiosks = ref<KioskRow[]>([]);
const sites = ref<{ public_id: string; name: string }[]>([]);
const codes = ref<Record<string, { code: string; expires_at: string }>>({});
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
// Dernière lecture réussie (heure du serveur et heure de réception) : après un échec, la liste gardée dit de quand elle
// date.
const lastRead = ref<{ at: string; receivedAt: number } | null>(null);
const stale = computed(() => !!loadError.value && !!lastRead.value && kiosks.value.length > 0);
const draft = reactive({ name: "", site: "", printer_name: "" });
let timer: ReturnType<typeof setInterval> | undefined;

// Retour de chaque action à côté de son bouton : succès comme échec.
const fb = useActionFeedback();
// Date et heure d'un bloc (« … 28 nov. 2026, / 09:44 ») : espaces insécables.
function unbroken(text: string) {
  return text.replace(/ /g, "\u00a0");
}
async function load() {
  let data: { kiosks: KioskRow[]; sites: { public_id: string; name: string }[]; server_time?: string };
  try {
    data = await api<typeof data>("/app/kiosks");
    loadError.value = null;
    lastRead.value = { at: data.server_time ?? new Date().toISOString(), receivedAt: Date.now() };
  } catch (e) {
    loadError.value = e; // la dernière liste reçue reste affichée sous l'alerte (relue toutes les 30 s)
    return;
  }
  kiosks.value = data.kiosks;
  sites.value = data.sites;
  if (!draft.site && data.sites[0]) draft.site = data.sites[0].public_id;
}
async function create() {
  const name = draft.name;
  const done = await fb.attempt(
    "create",
    () => api("/app/kiosks", { method: "POST", body: JSON.stringify({ kiosk: { ...draft } }) }),
    t("app.feedback.kiosk_created", { name }),
  );
  if (done) {
    draft.name = "";
    draft.printer_name = "";
    await load();
  }
}
// Renommage dans la page (audit neutre du 26/11 : boîte de dialogue du navigateur), une borne à la fois.
const renaming = ref<string | null>(null);
const newName = ref("");
function startRename(kiosk: KioskRow) {
  renaming.value = kiosk.public_id;
  newName.value = kiosk.name;
}
async function rename(kiosk: KioskRow) {
  const name = newName.value.trim();
  if (name && name !== kiosk.name) {
    await fb.run(
      `row:${kiosk.public_id}`,
      () =>
        api(`/app/kiosks/${kiosk.public_id}`, { method: "PATCH", body: JSON.stringify({ kiosk: { name } }) }),
      t("app.feedback.kiosk_renamed", { name }),
    );
  }
  renaming.value = null;
  await load();
}
// ADM-16 : entrée du site à laquelle appartient la tablette.
async function setEntrance(kiosk: KioskRow, entrance_key: string) {
  await fb.run(
    `entrance:${kiosk.public_id}`,
    () =>
      api(`/app/kiosks/${kiosk.public_id}`, {
        method: "PATCH",
        body: JSON.stringify({ kiosk: { entrance_key } }),
      }),
    t("app.feedback.saved"),
  );
  await load();
}
async function issueCode(kiosk: KioskRow) {
  const result = await fb.run(
    `row:${kiosk.public_id}`,
    () =>
      api<{ code: string; expires_at: string }>(`/app/kiosks/${kiosk.public_id}/activation_code`, {
        method: "POST",
      }),
    t("app.feedback.code_issued"),
  );
  if (result) codes.value = { ...codes.value, [kiosk.public_id]: result };
  await load();
}
// Borne de CET appareil (ADM-11, décision d'Axionyx du 28/11 21h48) : c'est le SERVEUR qui la désigne. Le cookie
// d'appareil (chemin /kiosk) n'accompagne jamais une requête /app : la page demande donc à /kiosk/state, qui authentifie
// ce cookie, quelle borne ce navigateur est ; sans borne activée ici : 401, aucune.
const currentKiosk = ref<string | null>(null);
// Réponse attendue par « Révoquer » : un clic parti avant elle prenait la borne de cet appareil pour une autre
// (confirmation habituelle au lieu du panneau ; instabilité de kiosk_revoke_current_spec, 02/12).
let currentKioskKnown: Promise<void> = Promise.resolve();
function loadCurrentKiosk() {
  currentKioskKnown = fetchCurrentKiosk();
  return currentKioskKnown;
}
async function fetchCurrentKiosk() {
  try {
    const response = await fetch("/kiosk/state", {
      credentials: "same-origin",
      headers: { Accept: "application/json" },
    });
    // Corps toujours lu, même refusé (401) : sinon la requête reste ouverte pour le navigateur.
    const body = await response.text();
    const data = response.ok ? (JSON.parse(body) as { kiosk?: { public_id: string } | null }) : null;
    currentKiosk.value = data?.kiosk?.public_id ?? null;
  } catch {
    currentKiosk.value = null;
  }
}
// Révoquer la borne de l'appareil utilisé : confirmation explicite dans un panneau (Échap ou « Annuler » : rien n'est
// révoqué) ; les autres bornes gardent la confirmation habituelle.
const revokingCurrent = ref<KioskRow | null>(null);
async function revoke(kiosk: KioskRow) {
  await currentKioskKnown;
  if (kiosk.public_id === currentKiosk.value) {
    revokingCurrent.value = kiosk;
    return;
  }
  if (!window.confirm(t("app.kiosk_revoke_confirm", { name: kiosk.name }))) return;
  await doRevoke(kiosk);
}
async function confirmRevokeCurrent() {
  const kiosk = revokingCurrent.value;
  revokingCurrent.value = null;
  if (!kiosk) return;
  await doRevoke(kiosk);
  // La borne de cet appareil est déconnectée tout de suite : sa prochaine requête /kiosk, refusée, efface le cookie.
  await loadCurrentKiosk();
}
async function doRevoke(kiosk: KioskRow) {
  await fb.run(
    `row:${kiosk.public_id}`,
    () => api(`/app/kiosks/${kiosk.public_id}/revoke`, { method: "POST" }),
    t("app.feedback.kiosk_revoked", { name: kiosk.name }),
  );
  await load();
}
// Heure de la dernière activité dans le fuseau du SITE de la tablette, jamais celui du navigateur (convention du lot 1).
function when(iso: string, timeZone: string) {
  return formatInZone(iso, locale.value, timeZone);
}
function status(kiosk: KioskRow) {
  if (kiosk.revoked_at) return t("app.kiosk_revoked");
  if (!kiosk.active) return t("app.kiosk_not_activated");
  if (kiosk.online) return t("app.kiosk_online");
  return kiosk.offline_since
    ? t("app.kiosk_offline_since", { time: when(kiosk.offline_since, kiosk.time_zone) })
    : t("app.kiosk_offline");
}

onMounted(() => {
  void load();
  if (manage) void loadCurrentKiosk();
  timer = setInterval(() => void load(), 30_000);
});
onBeforeUnmount(() => clearInterval(timer));
</script>

<template>
  <section class="panel">
    <h2>{{ t("app.kiosks") }}</h2>
    <FocusPanel
      v-if="revokingCurrent"
      :title="t('app.kiosk_revoke_current_title', { name: revokingCurrent.name })"
      testid="kiosk-revoke-current"
      @cancel="revokingCurrent = null"
    >
      <p class="flash flash--warning">{{ t("app.kiosk_revoke_current_warning") }}</p>
      <div class="actions-row">
        <button
          type="button"
          class="button button--danger"
          data-testid="kiosk-revoke-current-confirm"
          @click="confirmRevokeCurrent"
        >
          {{ t("app.kiosk_revoke_current_confirm") }}
        </button>
        <button
          type="button"
          class="button button--ghost"
          data-testid="kiosk-revoke-current-cancel"
          @click="revokingCurrent = null"
        >
          {{ t("app.kiosk_revoke_current_cancel") }}
        </button>
      </div>
    </FocusPanel>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <form v-if="manage && sites.length" class="filters" data-testid="kiosk-form" @submit.prevent="create">
      <label>
        {{ t("app.kiosk_name") }}
        <input v-model="draft.name" name="kiosk_name" required maxlength="120" />
      </label>
      <label>
        {{ t("app.visits.site") }}
        <select v-model="draft.site" name="kiosk_site" required>
          <option v-for="site in sites" :key="site.public_id" :value="site.public_id">{{ site.name }}</option>
        </select>
      </label>
      <label>
        {{ t("app.kiosk_printer") }}
        <input v-model="draft.printer_name" name="kiosk_printer" maxlength="120" />
      </label>
      <button type="submit" class="button button--small">{{ t("app.kiosk_create") }}</button>
      <ActionFeedback :feedback="fb" at="create" />
    </form>
    <p v-if="!loadError && kiosks.length === 0" class="muted">{{ t("app.no_kiosks") }}</p>
    <StaleNotice
      v-if="stale && lastRead"
      id="kiosks-stale"
      :at="lastRead.at"
      :received-at="lastRead.receivedAt"
      :time-zone="session.timeZone"
    />
    <ScrollRegion
      v-if="kiosks.length"
      :label="t('app.kiosks')"
      :class="{ 'live-stale': stale }"
      :aria-describedby="stale ? 'kiosks-stale' : undefined"
    >
      <table class="table" data-testid="kiosks">
        <thead>
          <tr>
            <th>{{ t("app.kiosks") }}</th>
            <th>{{ t("app.visits.site") }}</th>
            <th>{{ t("app.kiosk_status") }}</th>
            <th v-if="manage">{{ t("app.activation_code") }}</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="kiosk in kiosks" :key="kiosk.public_id" :data-kiosk="kiosk.name">
            <td>
              <form
                v-if="renaming === kiosk.public_id"
                class="inline-form"
                data-testid="kiosk-rename"
                @submit.prevent="rename(kiosk)"
              >
                <label :for="`kiosk-name-${kiosk.public_id}`">{{ t("app.kiosk_name") }}</label>
                <input :id="`kiosk-name-${kiosk.public_id}`" v-model="newName" required maxlength="120" />
                <button type="submit" class="button button--small">{{ t("app.kiosk_rename_save") }}</button>
                <button type="button" class="link" @click="renaming = null">
                  {{ t("app.kiosk_rename_cancel") }}
                </button>
              </form>
              <template v-else>
                {{ kiosk.name }}
                <span v-if="kiosk.printer_name" class="muted"> · {{ kiosk.printer_name }}</span>
              </template>
            </td>
            <td>
              {{ kiosk.site }}
              <select
                v-if="manage && (kiosk.entrances?.length ?? 0) > 1"
                :value="kiosk.entrance_key"
                :aria-label="t('app.admin.kiosk_entrance')"
                name="kiosk_entrance"
                @change="setEntrance(kiosk, ($event.target as HTMLSelectElement).value)"
              >
                <option v-for="option in kiosk.entrances" :key="option.key" :value="option.key">
                  {{ option.name }}
                </option>
              </select>
              <ActionFeedback :feedback="fb" :at="`entrance:${kiosk.public_id}`" />
            </td>
            <td data-testid="kiosk-status" :class="{ error: kiosk.offline_since }">{{ status(kiosk) }}</td>
            <td v-if="manage">
              <button type="button" class="button button--small" @click="issueCode(kiosk)">
                {{ t("app.issue_code") }}
              </button>
              <span v-if="codes[kiosk.public_id]" class="code" data-testid="activation-code">{{
                codes[kiosk.public_id].code
              }}</span>
              <!-- Validité du code (audit neutre du 26/11 : « durée non indiquée ») : heure du site, usage unique. -->
              <span v-if="codes[kiosk.public_id]" class="muted" data-testid="activation-code-validity">{{
                t("app.activation_code_until", {
                  time: unbroken(when(codes[kiosk.public_id].expires_at, kiosk.time_zone)),
                })
              }}</span>
              <button type="button" class="link" @click="startRename(kiosk)">
                {{ t("app.kiosk_rename_button") }}
              </button>
              <button v-if="kiosk.active" type="button" class="link" @click="revoke(kiosk)">
                {{ t("app.revoke") }}
              </button>
              <ActionFeedback :feedback="fb" :at="`row:${kiosk.public_id}`" />
            </td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
  </section>
</template>
