<script setup lang="ts">
import FileInput from "@/components/FileInput.vue";
import { computed, onBeforeUnmount, onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import { formatInZone } from "@/lib/datetime";
import FocusPanel from "@/app/components/FocusPanel.vue";
import SignaturePad from "@/kiosk/components/SignaturePad.vue";
import type { HostRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Colis reçus à l'accueil (OPT-01) : la réception enregistre un colis (destinataire de l'annuaire, transporteur,
// référence, photo de l'étiquette en option, réduite dans le navigateur avant l'envoi), le destinataire est prévenu par
// e-mail puis relancé ; la remise se fait contre signature au doigt, ou le colis est rendu au transporteur.
interface ParcelRow {
  id: string;
  recipient: string;
  carrier: string;
  reference: string | null;
  status: "awaiting" | "collected" | "returned";
  received_at: string;
  notified: boolean;
  reminders: number;
  // Plafond des relances (OPT-01, Parcel::MAX_REMINDERS) : affiché sur la ligne, « 1/3 ».
  reminders_max: number;
  label_photo: boolean;
  closed_at: string | null;
  closed_by: string | null;
  collector_name: string | null;
  signed: boolean;
}
interface ParcelList {
  sites: { public_id: string; name: string }[];
  site: { public_id: string; name: string; time_zone: string } | null;
  awaiting: ParcelRow[];
  closed: ParcelRow[];
}
const CARRIERS = ["La Poste", "DHL", "DPD", "UPS", "FedEx", "Planzer", "TNT"];
const LABEL_MAX_SIDE = 1600;
const { t, locale } = useI18n();
const data = ref<ParcelList | null>(null);
const site = ref("");
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », pour la liste comme pour la
// recherche du destinataire (avant : choix vides, en silence), jamais les colis d'un autre site sous l'alerte.
const loadError = ref<unknown>(null);
const searchError = ref<unknown>(null);
const notice = ref<string | null>(null);
// Où afficher le retour de la dernière action : sous « Réceptionner », dans le panneau de
// remise, ou en tête des colis en attente (la ligne remise ou retournée quitte la liste).
const noticeAt = ref<"receive" | "hand-over" | "awaiting">("receive");
const busy = ref(false);
const draft = reactive({ carrier: "", reference: "" });
const recipient = ref<HostRow | null>(null);
const query = ref("");
const hits = ref<HostRow[]>([]);
const label = ref<Blob | null>(null);
// Réduction de la photo en cours (OPT-01, MEDIUM du ci-fresh du gel 9c03b31d) : un clic sur « Enregistrer » avant la
// fin enregistrait le colis SANS photo, en silence. L'enregistrement attend la réduction ; le bouton est désactivé.
const preparing = ref(false);
let reducing: Promise<void> | null = null;
const labelInput = ref<InstanceType<typeof FileInput> | null>(null);
const handing = ref<ParcelRow | null>(null);
const signature = ref<string | null>(null);
const collector = ref("");
let timer: ReturnType<typeof setTimeout> | undefined;
// Annulé au démontage (11/12, Axionyx 12h11) : aucune recherche ni aucun rendu après avoir quitté l'écran.
onBeforeUnmount(() => clearTimeout(timer));

const zone = computed(() => data.value?.site?.time_zone ?? "UTC");
const at = (iso: string | null) => (iso ? formatInZone(iso, locale.value, zone.value) : "");

async function load() {
  const path = site.value ? `/app/parcels?site=${encodeURIComponent(site.value)}` : "/app/parcels";
  try {
    data.value = await api<ParcelList>(path);
    if (data.value.site) site.value = data.value.site.public_id;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
async function run(at: "receive" | "hand-over" | "awaiting", action: () => Promise<void>) {
  noticeAt.value = at;
  error.value = null;
  notice.value = null;
  busy.value = true;
  try {
    await action();
    await load();
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  } finally {
    busy.value = false;
  }
}
function search() {
  clearTimeout(timer);
  timer = setTimeout(async () => {
    searchError.value = null;
    if (query.value.trim().length < 3) return void (hits.value = []);
    try {
      hits.value = (
        await api<{ recipients: HostRow[] }>(
          `/app/parcels/recipients?q=${encodeURIComponent(query.value.trim())}`,
        )
      ).recipients;
    } catch (e) {
      hits.value = [];
      searchError.value = e;
    }
  }, 250);
}
function pick(host: HostRow) {
  recipient.value = host;
  hits.value = [];
  query.value = "";
}
// Photo de l'étiquette réduite à 1600 px en JPEG dans le navigateur (le serveur la ré-encode et retire ses métadonnées).
async function reduce(file: File): Promise<Blob> {
  try {
    const bitmap = await createImageBitmap(file);
    const scale = Math.min(1, LABEL_MAX_SIDE / Math.max(bitmap.width, bitmap.height));
    const canvas = document.createElement("canvas");
    canvas.width = Math.round(bitmap.width * scale);
    canvas.height = Math.round(bitmap.height * scale);
    canvas.getContext("2d")?.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    return (await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, "image/jpeg", 0.85))) ?? file;
  } catch {
    return file;
  }
}
function onLabel(event: Event) {
  const file = (event.target as HTMLInputElement).files?.[0];
  label.value = null;
  if (!file) {
    // Champ vidé pendant une réduction : elle ne remettra pas la photo retirée (revue 6114cb24, LOW).
    reducing = null;
    preparing.value = false;
    return;
  }
  preparing.value = true;
  const current: Promise<void> = reduce(file).then((blob) => {
    if (reducing === current) label.value = blob; // une photo choisie ensuite remplace celle-ci
  });
  reducing = current;
  void current.finally(() => {
    if (reducing === current) {
      reducing = null;
      preparing.value = false;
    }
  });
  return current;
}
async function receive() {
  if (!recipient.value) {
    noticeAt.value = "receive";
    return void (error.value = t("app.parcels.recipient_required"));
  }
  if (reducing) await reducing; // jamais un colis enregistré sans la photo choisie
  return run("receive", async () => {
    const form = new FormData();
    form.append("site", site.value);
    form.append("recipient", recipient.value!.login);
    form.append("carrier", draft.carrier);
    form.append("reference", draft.reference);
    if (label.value) form.append("label_photo", label.value, "etiquette.jpg");
    const result = await api<{ parcel: ParcelRow }>("/app/parcels", { method: "POST", body: form });
    notice.value = t(
      result.parcel.notified ? "app.parcels.received_notified" : "app.parcels.received_silent",
      {
        name: result.parcel.recipient,
      },
    );
    recipient.value = null;
    draft.carrier = "";
    draft.reference = "";
    label.value = null;
    labelInput.value?.clear();
  });
}
function openHandOver(parcel: ParcelRow) {
  handing.value = parcel;
  signature.value = null;
  collector.value = "";
}
function handOver() {
  const parcel = handing.value;
  if (!parcel || !signature.value) return;
  return run("hand-over", async () => {
    await api(`/app/parcels/${parcel.id}/collect`, {
      method: "POST",
      body: JSON.stringify({ signature: signature.value, collector_name: collector.value }),
    });
    handing.value = null;
    noticeAt.value = "awaiting";
    notice.value = t("app.parcels.collected_notice", { name: parcel.recipient });
  });
}
function giveBack(parcel: ParcelRow) {
  if (!window.confirm(t("app.parcels.confirm_return"))) return;
  return run("awaiting", async () => {
    await api(`/app/parcels/${parcel.id}/return`, { method: "POST" });
    notice.value = t("app.parcels.returned_notice");
  });
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="parcels">
    <h1>{{ t("app.parcels.title") }}</h1>
    <p class="muted">{{ t("app.parcels.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <div v-if="data && data.sites.length > 1" class="field">
      <label for="parcel-site">{{ t("app.visits.site") }}</label>
      <select id="parcel-site" v-model="site" name="site" @change="load">
        <option v-for="s in data.sites" :key="s.public_id" :value="s.public_id">{{ s.name }}</option>
      </select>
    </div>

    <form v-if="data?.site" class="form" data-testid="parcel-new" @submit.prevent="receive">
      <fieldset>
        <legend>{{ t("app.parcels.new") }}</legend>
        <p v-if="recipient" class="tag" data-testid="parcel-recipient">
          {{ recipient.name ?? recipient.login }}
          <button type="button" class="link" :aria-label="t('app.remove')" @click="recipient = null">
            ×
          </button>
        </p>
        <template v-else>
          <div class="field">
            <label for="parcel-recipient-search">{{ t("app.parcels.recipient") }}</label>
            <input id="parcel-recipient-search" v-model="query" autocomplete="off" @input="search" />
          </div>
          <LoadFailed v-if="searchError" :error="searchError" @retry="search" />
          <ul class="choices">
            <li v-for="host in hits" :key="host.login">
              <button type="button" class="link" @click="pick(host)">
                {{ host.name }}<span v-if="host.department" class="muted"> — {{ host.department }}</span>
              </button>
            </li>
          </ul>
        </template>
        <div class="field">
          <label for="parcel-carrier">{{ t("app.parcels.carrier") }}</label>
          <input
            id="parcel-carrier"
            v-model="draft.carrier"
            name="carrier"
            list="parcel-carriers"
            required
            maxlength="60"
          />
          <datalist id="parcel-carriers">
            <option v-for="c in CARRIERS" :key="c" :value="c" />
          </datalist>
        </div>
        <div class="field">
          <label for="parcel-reference">{{ t("app.parcels.reference") }}</label>
          <input id="parcel-reference" v-model="draft.reference" name="reference" maxlength="120" />
        </div>
        <div class="field">
          <label for="parcel-label">{{ t("app.parcels.label_photo") }}</label>
          <FileInput
            id="parcel-label"
            ref="labelInput"
            name="label_photo"
            accept="image/jpeg,image/png"
            capture="environment"
            @change="onLabel"
          />
        </div>
        <button type="submit" class="button" :disabled="busy || preparing" :aria-busy="preparing">
          {{ t("app.parcels.receive") }}
        </button>
        <template v-if="noticeAt === 'receive'">
          <p v-if="notice" role="status" class="flash flash--notice" data-testid="parcel-notice">
            {{ notice }}
          </p>
          <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
        </template>
      </fieldset>
    </form>

    <h3>{{ t("app.parcels.awaiting") }}</h3>
    <template v-if="noticeAt === 'awaiting'">
      <p v-if="notice" role="status" class="flash flash--notice" data-testid="parcel-notice">{{ notice }}</p>
      <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    </template>
    <p v-if="data && !loadError && !data.awaiting.length" class="muted">
      {{ t("app.parcels.none_awaiting") }}
    </p>
    <table v-else-if="data && !loadError" class="table" data-testid="parcels-awaiting">
      <thead>
        <tr>
          <th>{{ t("app.parcels.recipient_column") }}</th>
          <th>{{ t("app.parcels.carrier") }}</th>
          <th>{{ t("app.parcels.received_at") }}</th>
          <th>{{ t("app.parcels.reminders") }}</th>
          <th>
            <span class="visually-hidden">{{ t("app.desk.actions") }}</span>
          </th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="parcel in data.awaiting" :key="parcel.id" :data-parcel="parcel.id">
          <td>{{ parcel.recipient }}</td>
          <td>
            {{ parcel.carrier }}<span v-if="parcel.reference" class="cell-sub">{{ parcel.reference }}</span>
          </td>
          <td>{{ at(parcel.received_at) }}</td>
          <td data-testid="parcel-reminders">
            <template v-if="parcel.notified">
              {{ t("app.parcels.reminders_of", { count: parcel.reminders, max: parcel.reminders_max }) }}
              <span v-if="parcel.reminders >= parcel.reminders_max" class="cell-sub">{{
                t("app.parcels.reminders_done")
              }}</span>
            </template>
            <template v-else>{{ t("app.parcels.not_notified") }}</template>
          </td>
          <td>
            <a
              v-if="parcel.label_photo"
              class="link"
              :href="`/app/parcels/${parcel.id}/label_photo`"
              target="_blank"
              rel="noopener"
            >
              {{ t("app.parcels.view_label") }}
            </a>
            <button type="button" class="button" @click="openHandOver(parcel)">
              {{ t("app.parcels.hand_over") }}
            </button>
            <button type="button" class="link" @click="giveBack(parcel)">
              {{ t("app.parcels.return") }}
            </button>
          </td>
        </tr>
      </tbody>
    </table>

    <FocusPanel
      v-if="handing"
      :title="t('app.parcels.hand_over_title', { name: handing.recipient })"
      testid="parcel-hand-over"
      @cancel="handing = null"
    >
      <p class="muted">{{ t("app.parcels.sign_intro") }}</p>
      <SignaturePad @change="signature = $event" />
      <div class="field">
        <label for="parcel-collector">{{ t("app.parcels.collector_name") }}</label>
        <input id="parcel-collector" v-model="collector" name="collector_name" maxlength="120" />
      </div>
      <div class="actions">
        <button type="button" class="button" :disabled="!signature || busy" @click="handOver">
          {{ t("app.parcels.confirm_hand_over") }}
        </button>
        <button type="button" class="link" @click="handing = null">{{ t("app.desk.cancel") }}</button>
      </div>
      <p v-if="noticeAt === 'hand-over' && error" role="alert" class="flash flash--alert">{{ error }}</p>
    </FocusPanel>

    <h3>{{ t("app.parcels.closed") }}</h3>
    <p v-if="data && !loadError && !data.closed.length" class="muted">{{ t("app.parcels.none_closed") }}</p>
    <table v-else-if="data && !loadError" class="table" data-testid="parcels-closed">
      <tbody>
        <tr v-for="parcel in data.closed" :key="parcel.id">
          <td>{{ parcel.recipient }}</td>
          <td>{{ parcel.carrier }}</td>
          <td>{{ t(`app.parcels.statuses.${parcel.status}`) }} — {{ at(parcel.closed_at) }}</td>
          <td>
            {{ parcel.collector_name ?? ""
            }}<span v-if="parcel.closed_by" class="cell-sub">{{
              t("app.parcels.by", { name: parcel.closed_by })
            }}</span>
          </td>
          <td>
            <a
              v-if="parcel.signed"
              class="link"
              :href="`/app/parcels/${parcel.id}/signature`"
              target="_blank"
              rel="noopener"
            >
              {{ t("app.parcels.view_signature") }}
            </a>
          </td>
        </tr>
      </tbody>
    </table>
  </section>
</template>
