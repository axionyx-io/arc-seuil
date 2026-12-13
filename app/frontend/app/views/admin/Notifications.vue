<script setup lang="ts">
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import FocusPanel from "@/app/components/FocusPanel.vue";
import SmsPreview from "@/app/components/SmsPreview.vue";
import { computed, onMounted, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { formatInZone, formatInAppZone } from "@/lib/datetime";
import { api } from "@/lib/api";
import LoadFailed from "@/components/LoadFailed.vue";
import type { MailPart, NotificationRow } from "@/app/types";
// Envois (INT-03) : statut, tentatives et motif d'échec de chaque e-mail, sans contenu, destinataire masqué.
const { t, te, locale } = useI18n();
// Libellé lisible du gabarit (audit neutre du 26/11 : « host_mailer.visitor_arrived » à l'écran) ; clé brute en repli.
function templateLabel(template: string) {
  const key = `app.notifications.templates.${template.replace(/\./g, "_")}`;
  return te(key) ? t(key) : template;
}
const statuses = ["queued", "sending", "sent", "failed", "bounced", "replaced"] as const;
const status = ref("");
const page = ref(1);
// Rappel de la veille du visiteur d'une invitation (V2 point 9, Axionyx 02/12) : envoyé, prévu, ou pourquoi il n'y en aura pas.
type ReminderInfo = {
  state: "sent" | "planned" | "none";
  at?: string;
  channel?: "sms" | "email";
  sms_reason?: string;
  reason?: string;
  status?: string;
};
type Row = NotificationRow & { reminder?: ReminderInfo; cc?: string[] };
const rows = ref<Row[]>([]);
const counts = ref<Record<string, number>>({});
const more = ref(false);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais « Aucun envoi ».
const loadError = ref<unknown>(null);
// Motif d'échec en mots (refonte visuelle du 27/11) : le code technique ne reste qu'en infobulle pour l'exploitation.
// Statut d'une ligne SMS de démonstration : « Remis par e-mail » si le relais réel est
// parti, sinon « Copie de démonstration » (visible ici et dans la boîte de démo) ; jamais « Envoyé » pour un SMS qui
// n'est pas parti comme tel. Les autres lignes gardent leur statut.
function statusLabel(row: NotificationRow): string {
  if (row.demo_sms && row.status === "sent") {
    // Quota d'e-mails du jour atteint : ni copie ni relais, jamais « Copie de démonstration ».
    if (row.demo_sms.relay === "quota") return t("app.notifications.demo_sms.status_quota");
    return row.demo_sms.relay === "relayed"
      ? t("app.notifications.demo_sms.status_relayed")
      : t("app.notifications.demo_sms.status_copy");
  }
  return t(`app.notifications.statuses.${row.status}`);
}
function reminderLabel(reminder: ReminderInfo): string {
  if (reminder.state === "none") return t(`app.notifications.reminder.none.${reminder.reason}`);
  const channel = reminder.channel ? t(`app.notifications.reminder.channel.${reminder.channel}`) : "";
  const at = reminder.at ? when(reminder.at) : "";
  const base = t(`app.notifications.reminder.${reminder.state}`, { at, channel });
  return reminder.sms_reason
    ? `${base} ${t(`app.notifications.reminder.sms_reason.${reminder.sms_reason}`)}`
    : base;
}
function failureReason(code: string | null): string {
  if (!code) return "";
  if (code === "DemoOutage") return t("app.notifications.demo_outage");
  const known: Record<string, string> = {
    périmé: "stale",
    "destinataire sans adresse": "no_address",
    "mise en file refusée": "enqueue_refused",
    sms_unlinked: "sms_unlinked",
  };
  if (known[code]) return t(`app.notifications.reasons.${known[code]}`);
  if (/Timeout|Timed?Out|ECONN|Unreachable|SocketError/i.test(code))
    return t("app.notifications.reasons.timeout");
  if (/SMTP|Auth|Refused|Fatal|Syntax/i.test(code)) return t("app.notifications.reasons.refused");
  return t("app.notifications.reasons.other");
}
async function load() {
  try {
    const query = new URLSearchParams({ page: String(page.value) });
    if (status.value) query.set("status", status.value);
    const result = await api<{
      notifications: Row[];
      more: boolean;
      counts: Record<string, number>;
    }>(`/app/admin/notifications?${query.toString()}`);
    rows.value = result.notifications;
    more.value = result.more;
    counts.value = result.counts;
    loadError.value = null;
  } catch (e) {
    rows.value = [];
    more.value = false;
    loadError.value = e;
  }
}
function when(iso: string | null) {
  return iso ? formatInAppZone(iso, locale.value, { dateStyle: "short", timeStyle: "short" }) : "";
}
// Démonstration (refonte visuelle 27/11, points 9 et 18) : SMS remis par e-mail ; son texte se voit dans un aperçu façon
// téléphone, le relais réel ou le motif du repli sur la ligne. Le serveur n'envoie ce contenu qu'en démonstration.
const preview = ref<NotificationRow | null>(null);
// Démonstration : l'e-mail tel que reçu, la boîte de démonstration n'étant pas exposée.
const mailPreview = ref<NotificationRow | null>(null);
// E-mail « comme reçu » (lot fix2) : reconstruit en texte riche depuis les blocs du serveur, sans v-html (CSP stricte).
// Retour d'Axionyx (28/11 19h37) : les liens d'un e-mail au visiteur sont PERSONNELS (jetons) ; depuis l'administration
// ils ne s'ouvrent JAMAIS. Le serveur ne renvoie que leur libellé ; ici, bouton désactivé (même libellé), info-bulle et
// texte accessible « Lien personnel du visiteur, non ouvert depuis l'administration » ; aucun href. Une adresse restée
// dans un texte arrive remplacée par LINK_MARK, montrée de même (« un lien »), et toute URL résiduelle est masquée.
const LINK_MARK = "[[lien]]";
const URL_RE = /https?:\/\/[^\s<>"']+/gi;
type Piece =
  | { kind: "text"; text: string }
  | { kind: "link"; label: string }
  | { kind: "image"; alt: string }
  | { kind: "br" };
function linkPiece(label?: string): Piece {
  const clean =
    label && label !== LINK_MARK && !/https?:\/\//i.test(label)
      ? label
      : t("app.notifications.demo_mail.a_link");
  return { kind: "link", label: clean };
}
function splitMarks(text: string): Piece[] {
  return text
    .replace(URL_RE, LINK_MARK)
    .split(LINK_MARK)
    .flatMap((chunk, i): Piece[] => [
      ...(i ? [linkPiece()] : []),
      ...(chunk !== "" ? [{ kind: "text" as const, text: chunk }] : []),
    ]);
}
function pieces(parts: MailPart[]): Piece[] {
  return parts.flatMap((part): Piece[] => {
    if (part.br) return [{ kind: "br" }];
    if (part.alt !== undefined) return [{ kind: "image", alt: part.alt }];
    if (part.link) return [linkPiece(part.label)];
    return splitMarks(part.text ?? part.label ?? "");
  });
}
function mailBlocks(row: NotificationRow): Piece[][] {
  const mail = row.demo_mail;
  if (!mail) return [];
  if (mail.blocks?.length) return mail.blocks.map((block) => pieces(block.parts));
  return (mail.text ?? "")
    .split(/\n{2,}/)
    .filter((paragraph) => paragraph.trim() !== "")
    .map((paragraph) =>
      paragraph
        .split("\n")
        .flatMap((line, i): Piece[] => (i ? [{ kind: "br" }, ...splitMarks(line)] : splitMarks(line))),
    );
}
const personalLink = computed(() => t("app.notifications.demo_mail.personal_link"));
function mailTime(row: NotificationRow) {
  const zone = row.demo_mail?.time_zone;
  const at = row.sent_at ?? row.created_at;
  return zone ? formatInZone(at, locale.value, zone) : when(at);
}
// Tour du CDC du 28/11 (lot B, B1) : UNE phrase vraie par ligne. Une copie part toujours dans la boîte de démonstration
// (DemoSms.deliver!) ; le relais réel (liste blanche seulement) ajoute son sort. Avant : « remis par e-mail » puis
// « Visible ici seulement » sur la même ligne, alors que la copie était partie.
function relayLabel(row: NotificationRow) {
  const demo = row.demo_sms;
  if (!demo) return "";
  if (row.status !== "sent") return t("app.notifications.demo_sms.copy_pending");
  if (!demo.relay) return t("app.notifications.demo_sms.copy_only");
  if (demo.relay === "quota") return t("app.notifications.demo_sms.quota");
  const code = demo.relay.startsWith("failed_http_") ? "failed_http" : demo.relay;
  const key = `app.notifications.demo_sms.relay.${code}`;
  if (!te(key)) return t("app.notifications.demo_sms.copy_only");
  const relay = t(key, { address: demo.relayed_to ?? "—", code: demo.relay.replace("failed_http_", "") });
  return t("app.notifications.demo_sms.copy_line", { relay });
}
function previewTime(row: NotificationRow) {
  const zone = row.demo_sms?.time_zone;
  return zone ? formatInZone(row.created_at, locale.value, zone) : when(row.created_at);
}
watch(status, () => {
  page.value = 1;
  void load();
});
watch(page, load);
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="notifications">
    <h1>{{ t("app.notifications.title") }}</h1>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <ul class="tags">
      <li v-for="(count, name) in counts" :key="name" class="tag">
        {{ t(`app.notifications.statuses.${name}`) }} : {{ count }}
      </li>
    </ul>
    <form class="filters" @submit.prevent>
      <label>
        {{ t("app.visits.status") }}
        <select v-model="status" name="status">
          <option value="">{{ t("app.registry.all") }}</option>
          <option v-for="name in statuses" :key="name" :value="name">
            {{ t(`app.notifications.statuses.${name}`) }}
          </option>
        </select>
      </label>
    </form>
    <FocusPanel
      v-if="preview?.demo_sms"
      :title="t('app.notifications.demo_sms.title')"
      testid="sms-preview"
      @cancel="preview = null"
    >
      <SmsPreview
        :number="preview.recipient"
        :time="previewTime(preview)"
        :body="preview.demo_sms.body"
        :note="relayLabel(preview)"
      />
      <button type="button" class="button button--small" @click="preview = null">
        {{ t("common.close") }}
      </button>
    </FocusPanel>
    <FocusPanel
      v-if="mailPreview?.demo_mail"
      :title="t('app.notifications.demo_mail.title')"
      testid="mail-preview"
      @cancel="mailPreview = null"
    >
      <p class="muted" data-testid="mail-preview-note">{{ t("app.notifications.demo_mail.note") }}</p>
      <dl class="mail-meta">
        <dt>{{ t("app.notifications.recipient") }}</dt>
        <dd>{{ mailPreview.recipient }}</dd>
        <dt>{{ t("app.notifications.demo_mail.sent_at") }}</dt>
        <dd>{{ mailTime(mailPreview) }}</dd>
        <dt>{{ t("app.notifications.demo_mail.subject") }}</dt>
        <dd data-testid="mail-subject">{{ mailPreview.demo_mail.subject }}</dd>
      </dl>
      <!-- Cadre défilant : ses boutons de lien sont désactivés, donc jamais focalisables ; le
           cadre l'est (tabindex=0, région nommée) pour défiler au clavier (flèches, Page suiv., Fin). -->
      <div
        class="mail-text"
        data-testid="mail-text"
        tabindex="0"
        role="region"
        :aria-label="t('app.notifications.demo_mail.content_label')"
      >
        <p v-for="(block, b) in mailBlocks(mailPreview)" :key="b">
          <template v-for="(piece, i) in block" :key="i">
            <br v-if="piece.kind === 'br'" />
            <button
              v-else-if="piece.kind === 'link'"
              type="button"
              class="button button--small mail-link"
              data-testid="mail-link"
              disabled
              :title="personalLink"
              :aria-label="`${piece.label} — ${personalLink}`"
            >
              {{ piece.label }}
            </button>
            <span v-else-if="piece.kind === 'image'" class="tag mail-image" data-testid="mail-image">{{
              t("app.notifications.demo_mail.image", { alt: piece.alt })
            }}</span>
            <template v-else>{{ piece.text }}</template>
          </template>
        </p>
      </div>
      <template v-if="mailPreview.demo_mail.attachments.length">
        <h3>{{ t("app.notifications.demo_mail.attachments") }}</h3>
        <ul data-testid="mail-attachments">
          <li v-for="(file, i) in mailPreview.demo_mail.attachments" :key="i">
            {{ file.filename }} ({{ file.type }})
          </li>
        </ul>
      </template>
      <button type="button" class="button button--small" @click="mailPreview = null">
        {{ t("common.close") }}
      </button>
    </FocusPanel>
    <ScrollRegion v-if="rows.length" :label="t('app.notifications.title')">
      <table class="table">
        <thead>
          <tr>
            <th>{{ t("app.notifications.created_at") }}</th>
            <th>{{ t("app.notifications.template") }}</th>
            <th>{{ t("app.notifications.channel") }}</th>
            <th>{{ t("app.notifications.recipient") }}</th>
            <th>{{ t("app.visits.status") }}</th>
            <th>{{ t("app.notifications.attempts") }}</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="(row, index) in rows" :key="index" :data-status="row.status">
            <td>{{ when(row.created_at) }}</td>
            <td>
              {{ templateLabel(row.template) }}
              <span
                v-if="row.reminder"
                class="cell-sub"
                data-testid="reminder-status"
                :data-state="row.reminder.state"
                >{{ reminderLabel(row.reminder) }}</span
              >
            </td>
            <td>
              {{
                te(`app.notifications.channels.${row.channel}`)
                  ? t(`app.notifications.channels.${row.channel}`)
                  : row.channel
              }}
            </td>
            <td>
              {{ row.recipient }}
              <span v-if="row.cc?.length" class="cell-sub" data-testid="cc">{{
                t("app.notifications.cc", { list: row.cc.join(", ") })
              }}</span>
            </td>
            <td>
              {{ statusLabel(row) }}
              <!-- Motif d'échec sous le statut (ordre d'Axionyx du 28/11 : colonne « Motif » collée au
                   bord droit, écrasée par les dates et les adresses) ; le code technique reste en infobulle. -->
              <span v-if="row.error" class="cell-sub" data-testid="failure-reason" :title="row.error">{{
                failureReason(row.error)
              }}</span>
              <template v-if="row.demo_sms">
                <span class="muted sms-demo" data-testid="sms-demo-note">{{ relayLabel(row) }}</span>
                <button type="button" class="link" data-action="show-sms" @click="preview = row">
                  {{ t("app.notifications.demo_sms.show") }}
                </button>
              </template>
              <button
                v-else-if="row.demo_mail"
                type="button"
                class="link sms-demo"
                data-action="show-mail"
                @click="mailPreview = row"
              >
                {{ t("app.notifications.demo_mail.show") }}
              </button>
              <span v-else-if="row.simulated" class="tag" data-testid="simulated">{{
                t("app.notifications.simulated")
              }}</span>
              <span v-if="row.frozen_links_expired" class="muted" data-testid="frozen-links-expired">{{
                t("app.notifications.frozen_links_expired")
              }}</span>
            </td>
            <td>{{ row.attempts }}</td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
    <p v-else-if="!loadError" class="muted">{{ t("app.notifications.none") }}</p>
    <nav v-if="page > 1 || more" class="app-nav">
      <button v-if="page > 1" type="button" class="link" @click="page -= 1">
        {{ t("app.visits.previous") }}
      </button>
      <button v-if="more" type="button" class="link" @click="page += 1">{{ t("app.visits.next") }}</button>
    </nav>
  </section>
</template>
<style scoped>
.sms-demo {
  display: block;
}
.mail-meta {
  display: grid;
  grid-template-columns: max-content 1fr;
  gap: 0.25rem 0.75rem;
  margin: 0 0 0.75rem;
}
.mail-meta dt {
  font-weight: 600;
}
.mail-meta dd {
  margin: 0;
  overflow-wrap: anywhere;
}
.mail-link {
  margin: 0.25rem 0;
}
/* Contour de focus DANS le cadre : il ne chevauche plus « Pièces jointes » ; même couleur
   et même épaisseur que le contour du back-office (contraste inchangé). */
.mail-text:focus-visible {
  outline-offset: -3px;
}
.mail-text {
  margin-bottom: 0.75rem;
  overflow-wrap: anywhere;
  max-height: 60vh;
  overflow-y: auto;
  padding: 0.75rem;
  border: 1px solid var(--border);
  border-radius: 0.375rem;
}
</style>
