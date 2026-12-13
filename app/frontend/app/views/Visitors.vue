<script setup lang="ts">
import Pager from "@/app/components/Pager.vue";
import { onMounted, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { useRouter } from "vue-router";
import { api } from "@/lib/api";
import LoadFailed from "@/components/LoadFailed.vue";
import { useSessionStore } from "@/app/stores/session";
import AddressBookImport from "@/app/components/AddressBookImport.vue";
import VisitorCorrections from "@/app/components/VisitorCorrections.vue";
import type { VisitorBookRow } from "@/app/types";
import { formatInAppZone } from "@/lib/datetime";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
// Carnet d'adresses (VIS-10) : carnet personnel de l'hôte, tout le carnet en lecture pour la réception ; recherche
// par début de mot du nom, du prénom ou de l'entreprise (3 lettres au moins, jetons chiffrés) ou hôte ; « réutiliser » ouvre une visite préremplie (VIS-01).
const { t, locale } = useI18n();
const router = useRouter();
const session = useSessionStore();
const query = ref("");
const host = ref("");
const page = ref(1);
const visitors = ref<VisitorBookRow[]>([]);
const more = ref(false);
const perPage = ref(20);
const total = ref<number | null>(null);
// Début de nom trop courant : seules les fiches candidates les plus récentes ont été parcourues.
const narrow = ref(false);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais « Aucun visiteur ».
const loadError = ref<unknown>(null);
const canBook = () => session.can("visits.create_any") || session.can("visits.create_own");
const withdrawError = ref<string | null>(null);
const editing = ref<string | null>(null);
const phoneDraft = ref("");
const phoneError = ref<string | null>(null);
// Effacement du numéro : geste explicite en deux temps, sur place (aucun panneau ni <dialog>).
const erasing = ref<string | null>(null);
// Confirmation à l'endroit du clic, zone role="status" (2e geste du 02/12, décision 02h58).
const fb = useActionFeedback();
function day(iso: string) {
  return formatInAppZone(iso, locale.value, { dateStyle: "medium" });
}
// Libellé EXACT de chaque accord SMS (usage et visite), puis l'état d'un retrait.
function smsLines(visitor: VisitorBookRow): string[] {
  const sms = visitor.sms;
  if (!sms) return [];
  const lines: string[] = [];
  if (sms.reminders_at) lines.push(t("app.visitors.sms_reminders", { date: day(sms.reminders_at) }));
  for (const v of sms.visits)
    lines.push(
      t(v.scope === "wifi" ? "app.visitors.sms_wifi_visit" : "app.visitors.sms_link_visit", {
        date: day(v.date),
      }),
    );
  if (lines.length === 0 && sms.withdrawn_at)
    lines.push(t("app.visitors.sms_withdrawn", { date: day(sms.withdrawn_at) }));
  return lines;
}
function editPhone(visitor: VisitorBookRow) {
  editing.value = visitor.public_id;
  phoneDraft.value = "";
  phoneError.value = null;
}
// Téléphone de la fiche saisi par l'accueil (décision 23h18) : journalisé masqué par le serveur ; jamais relu en clair.
async function savePhone(visitor: VisitorBookRow, erase = false) {
  phoneError.value = null;
  // Champ laissé vide : rien n'est envoyé, rien ne change (contrôle du code 23h44) ; vider = « Effacer le numéro ».
  fb.clear();
  if (!erase && !phoneDraft.value) {
    editing.value = null;
    return;
  }
  try {
    const result = await api<{ visitor: VisitorBookRow }>(
      `/app/visitors/${encodeURIComponent(visitor.public_id)}`,
      {
        method: "PATCH",
        body: JSON.stringify({ visitor: erase ? { phone: "", erase: true } : { phone: phoneDraft.value } }),
      },
    );
    Object.assign(visitor, result.visitor);
    editing.value = null;
    erasing.value = null;
    fb.ok(
      `phone:${visitor.public_id}`,
      erase ? t("app.visitors.phone_erased") : t("app.visitors.phone_saved"),
    );
  } catch (e) {
    const fields = (e as { payload?: { fields?: Record<string, string> } }).payload?.fields;
    phoneError.value = fields?.phone ?? t("common.error");
  }
}
// Retrait de l'accord SMS durable par l'accueil : journalisé par le serveur ; plus
// aucun SMS de rappel, même pour une visite déjà créée.
async function withdrawSms(visitor: VisitorBookRow) {
  withdrawError.value = null;
  try {
    const result = await api<{ visitor: VisitorBookRow }>(
      `/app/visitors/${encodeURIComponent(visitor.public_id)}/sms_consent`,
      { method: "DELETE" },
    );
    Object.assign(visitor, result.visitor);
  } catch {
    withdrawError.value = t("common.error");
  }
}
async function load() {
  const params = new URLSearchParams({ page: String(page.value) });
  if (query.value.trim()) params.set("q", query.value.trim());
  if (host.value.trim()) params.set("host", host.value.trim());
  try {
    const result = await api<{
      visitors: VisitorBookRow[];
      more: boolean;
      per_page: number;
      total: number;
      narrow?: boolean;
    }>(`/app/visitors?${params}`);
    visitors.value = result.visitors;
    more.value = result.more;
    perPage.value = result.per_page;
    total.value = result.total;
    narrow.value = result.narrow === true;
    loadError.value = null;
  } catch (e) {
    visitors.value = [];
    more.value = false;
    total.value = null;
    narrow.value = false;
    loadError.value = e;
  }
}
function search() {
  if (page.value === 1) void load();
  else page.value = 1;
}
function reuse(visitor: VisitorBookRow) {
  void router.push({ path: "/visits/new", query: { visitor: visitor.public_id } });
}
// Morceaux d'une adresse e-mail, chacun finissant par « @ » ou « . » (sauf le dernier) : points de coupure naturels.
function emailParts(email: string | null | undefined): string[] {
  return email ? email.split(/(?<=[@.])/) : [];
}
watch(page, load);
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="visitor-book">
    <h1>{{ t("app.visitors.title") }}</h1>
    <VisitorCorrections @applied="load" />
    <form class="form form--inline" role="search" @submit.prevent="search">
      <div class="field">
        <label for="book-q">{{ t("app.visitors.query") }}</label>
        <input id="book-q" v-model="query" type="search" autocomplete="off" />
      </div>
      <div v-if="session.can('visitors.read_all') || session.can('visits.create_any')" class="field">
        <label for="book-host">{{ t("app.visits.host") }}</label>
        <input id="book-host" v-model="host" type="search" autocomplete="off" />
      </div>
      <button type="submit" class="button button--small">{{ t("app.visitors.search") }}</button>
    </form>
    <p class="muted">{{ t("app.visitors.search_hint") }}</p>
    <p v-if="narrow" role="status" class="flash" data-testid="visitors-narrow">
      {{ t("app.visitors.narrow") }}
    </p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <p v-if="!loadError && visitors.length === 0" class="muted">{{ t("app.visitors.none") }}</p>
    <Pager v-model:page="page" :more="more" :count="visitors.length" :per-page="perPage" :total="total" />
    <table v-if="visitors.length" class="table" data-testid="visitors">
      <thead>
        <tr>
          <th>{{ t("app.visitors.name") }}</th>
          <th>{{ t("app.visits.company") }}</th>
          <th>{{ t("app.visits.email") }}</th>
          <th>{{ t("app.visitors.book") }}</th>
          <th v-if="canBook()" :aria-label="t('app.visitors.reuse')"></th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="visitor in visitors" :key="visitor.public_id" :data-visitor="visitor.public_id">
          <!-- V2-4 : civilité du contact (Madame, Monsieur), jamais devinée ; sur sa propre ligne, au-dessus du nom, pour
               que la colonne ne s'élargisse pas (tableau tenu dans sa carte à 1024 px en allemand, §7.5). -->
          <td>
            <span
              v-if="visitor.salutation"
              class="muted visitor-salutation"
              data-testid="visitor-salutation"
              >{{ t(`app.visits.salutations.${visitor.salutation}`) }}</span
            >
            {{ [visitor.first_name, visitor.last_name].filter(Boolean).join(" ") }}
            <span v-if="visitor.possible_duplicate" class="badge" data-testid="visitor-possible-duplicate">{{
              t("app.visitors.possible_duplicate")
            }}</span>
          </td>
          <td>
            {{ visitor.company
            }}<span v-if="visitor.job_title" class="muted visitor-job-title" data-testid="visitor-job-title"
              ><template v-if="visitor.company"> · </template>{{ visitor.job_title }}</span
            >
          </td>
          <!-- Adresse coupée à ses points naturels : un <wbr> après « @ » et après chaque « . » ;
               un morceau qui ne tient pas dans la colonne se coupe en dernier recours (overflow-wrap: anywhere, sans
               aucun seuil de longueur : une longueur ne garantit jamais une largeur). Texte échappé (pas de v-html) ; la
               copie de l'adresse reste intacte. -->
          <td class="cell-email">
            <!-- L'adresse seule (coupée après « @ », « . » ou « - », VIS-10) ; le téléphone et les lignes SMS du lot B suivent
                 dans la même cellule, chacun dans son élément. -->
            <span class="visitor-email" data-testid="visitor-email"
              ><template v-for="(part, i) in emailParts(visitor.email)" :key="i"
                >{{ part }}<wbr v-if="i < emailParts(visitor.email).length - 1" /></template
            ></span>
            <span v-if="visitor.phone_masked" class="cell-sub" data-testid="contact-phone">{{
              t("app.visitors.phone", { number: visitor.phone_masked })
            }}</span>
            <span
              v-for="(line, i) in smsLines(visitor)"
              :key="i"
              class="cell-sub"
              data-testid="sms-consent"
              >{{ line }}</span
            >
            <button
              v-if="visitor.sms_consent_active"
              type="button"
              class="link"
              data-action="withdraw-sms"
              @click="withdrawSms(visitor)"
            >
              {{ t("app.visitors.sms_withdraw") }}
            </button>
            <ActionFeedback :feedback="fb" :at="`phone:${visitor.public_id}`" />
            <template v-if="visitor.can_edit_phone">
              <form
                v-if="editing === visitor.public_id"
                class="inline-form"
                data-testid="phone-form"
                @submit.prevent="savePhone(visitor)"
              >
                <label :for="`phone-${visitor.public_id}`">{{ t("app.visitors.phone_label") }}</label>
                <input
                  :id="`phone-${visitor.public_id}`"
                  v-model.trim="phoneDraft"
                  type="tel"
                  autocomplete="off"
                />
                <button type="submit" class="button button--small">{{ t("app.save") }}</button>
                <span v-if="phoneError" class="field-error" role="alert">{{ phoneError }}</span>
              </form>
              <template v-else>
                <button type="button" class="link" data-action="edit-phone" @click="editPhone(visitor)">
                  {{ visitor.phone_masked ? t("app.visitors.phone_change") : t("app.visitors.phone_edit") }}
                </button>
                <template v-if="visitor.phone_masked">
                  <button
                    v-if="erasing !== visitor.public_id"
                    type="button"
                    class="link"
                    data-action="erase-phone"
                    @click="erasing = visitor.public_id"
                  >
                    {{ t("app.visitors.phone_erase") }}
                  </button>
                  <template v-else>
                    <button
                      type="button"
                      class="link"
                      data-action="confirm-erase-phone"
                      @click="savePhone(visitor, true)"
                    >
                      {{ t("app.visitors.phone_erase_confirm") }}
                    </button>
                    <button
                      type="button"
                      class="link"
                      data-action="cancel-erase-phone"
                      @click="erasing = null"
                    >
                      {{ t("app.visitors.phone_erase_cancel") }}
                    </button>
                  </template>
                </template>
              </template>
            </template>
          </td>
          <td>
            {{
              visitor.book === "shared"
                ? t("app.visitors.shared")
                : t("app.visitors.private", { owner: visitor.owner ?? "" })
            }}
          </td>
          <td v-if="canBook()">
            <button type="button" class="button button--small" data-action="reuse" @click="reuse(visitor)">
              {{ t("app.visitors.reuse") }}
            </button>
          </td>
        </tr>
      </tbody>
    </table>
    <p v-if="withdrawError" class="flash flash--alert" role="alert">{{ withdrawError }}</p>
    <AddressBookImport v-if="canBook()" @imported="search" />
  </section>
</template>
