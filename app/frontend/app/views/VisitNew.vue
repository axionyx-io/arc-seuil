<script setup lang="ts">
import FileInput from "@/components/FileInput.vue";
import { computed, onMounted, reactive, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { RouterLink, useRoute, useRouter } from "vue-router";
import { api, errorMessage } from "@/lib/api";
import { setPendingNotice } from "@/lib/notice";
import VisitHostPicker from "@/app/components/VisitHostPicker.vue";
import type { HostRow, InboundInvitation, VisitFormData, VisitorBookRow, VisitorDraft } from "@/app/types";
import { wallClockInZone } from "@/lib/zoned";
import { appTimeZone } from "@/lib/datetime";
import { isPastDay, pastDayLabel, serverClock, type ServerClock } from "@/lib/past_day";
import { recurrenceSummary } from "@/lib/recurrence";
import LoadFailed from "@/components/LoadFailed.vue";
// Pré-enregistrement d'une visite (VIS-01) : la réception choisit l'hôte, l'hôte est l'hôte (VIS-02) ; un ou
// plusieurs visiteurs ; date et heure dans le fuseau du site.
const { t, locale } = useI18n();
const router = useRouter();
const route = useRoute();
const data = ref<VisitFormData | null>(null);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const fields = ref<Record<string, string>>({});
const form = reactive({
  site: "",
  visitor_type: "",
  date: "",
  time: "10:00",
  duration_min: 60,
  purpose: "",
  host: "",
  participants_count: 1,
  // Annonce intranet (INT-05) : cochée par défaut selon le type ; titre sans nom de personne.
  announce: false,
  announcement_title: "",
  announcement_audience: "",
});
// Récurrence (VIS-06) : quotidienne (jours ouvrés possibles), hebdomadaire ou mensuelle, jusqu'à une date (1 an au plus).
const recurrence = reactive({ freq: "", interval: 1, until: "", weekdays_only: true });
// Récapitulatif de la série avant l'enregistrement (refonte visuelle du 27/11, point 16) : quels jours (jours ouvrés ou
// week-end compris), de quand à quand, combien de visites — le même compte que le serveur.
const seriesSummary = computed(() =>
  recurrence.freq ? recurrenceSummary(form.date, recurrence, t, locale.value) : null,
);
const hostName = ref("");
// ADM-13 : langue du visiteur, par défaut celle de l'entité (ou celle mémorisée sur son contact du carnet).
function blankVisitor(): VisitorDraft {
  return {
    salutation: "",
    first_name: "",
    last_name: "",
    company: "",
    email: "",
    phone: "",
    locale: data.value?.default_locale ?? "",
  };
}
const visitors = ref<VisitorDraft[]>([blankVisitor()]);
// Le défaut de l'annonce intranet suit le type choisi (INT-05).
watch(
  () => form.visitor_type,
  (id) => {
    form.announce = data.value?.visitor_types.find((v) => v.public_id === id)?.announce_default === true;
  },
);
const group = computed(
  () => data.value?.visitor_types.find((v) => v.public_id === form.visitor_type)?.group_visit === true,
);
const zone = computed(() => data.value?.sites.find((s) => s.public_id === form.site)?.time_zone ?? "");
// Jour passé (relecture2 08/12 15h16 : une visite du 05.01.2026 acceptée sans rien dire) : voir lib/past_day. La visite
// reste enregistrable.
const clock = ref<ServerClock | null>(null);
const pastDate = computed(() =>
  isPastDay(form.date, zone.value || appTimeZone(), clock.value)
    ? pastDayLabel(form.date, locale.value)
    : null,
);
function pickHost(host: HostRow) {
  form.host = host.login;
  hostName.value = host.name ?? host.login;
}
// Import d'une liste (VIS-07) : le serveur renvoie les lignes valables et les numéros de lignes refusées.
const importErrors = ref<{ line: number; fields: Record<string, string> }[]>([]);
const importMessage = ref<string | null>(null);
async function importFile(event: Event) {
  const file = (event.target as HTMLInputElement).files?.[0];
  if (!file) return;
  importErrors.value = [];
  importMessage.value = null;
  const body = new FormData();
  body.append("file", file);
  try {
    const result = await api<{
      visitors: Partial<VisitorDraft>[];
      errors: { line: number; fields: Record<string, string> }[];
    }>("/app/visits/import", { method: "POST", body });
    // Les visiteurs importés s'AJOUTENT à ceux déjà saisis (relecture b18) ; une ligne vide de départ est remplacée.
    const kept = visitors.value.filter((v) => v.last_name.trim() || v.first_name.trim() || v.email.trim());
    visitors.value = [
      ...kept,
      ...result.visitors.map((v) => ({
        salutation: v.salutation ?? "",
        first_name: v.first_name ?? "",
        last_name: v.last_name ?? "",
        company: v.company ?? "",
        email: v.email ?? "",
        phone: v.phone ?? "",
        locale: data.value?.default_locale ?? "",
      })),
    ];
    importErrors.value = result.errors;
    importMessage.value = t("app.visits.import.done", { count: result.visitors.length });
    // Groupe : le nombre de participants suit au moins les visiteurs de la liste (audit neutre du 26/11 : restait à 1).
    const named = visitors.value.filter((v) => v.last_name.trim()).length;
    form.participants_count = Math.min(500, Math.max(form.participants_count || 1, named));
  } catch (e) {
    importMessage.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
function addVisitor() {
  visitors.value = [...visitors.value, blankVisitor()];
}
function removeVisitor(index: number) {
  visitors.value = visitors.value.filter((_, i) => i !== index);
}
// Invitation Outlook (INT-11, VIS-15) : date et heure dans le fuseau du site choisi, durée, objet et visiteurs externes.
const invitation = ref<InboundInvitation | null>(null);
function splitName(name: string | null, email: string) {
  const words = (name ?? email.split("@")[0]).trim().split(/\s+/);
  return words.length > 1
    ? { first_name: words.slice(0, -1).join(" "), last_name: words[words.length - 1] }
    : { first_name: "", last_name: words[0] };
}
function applyInvitationTime() {
  const zone = data.value?.sites.find((s) => s.public_id === form.site)?.time_zone;
  if (!invitation.value?.starts_at || !zone) return;
  const local = wallClockInZone(invitation.value.starts_at, zone);
  form.date = local.date;
  form.time = local.time;
}
async function prefillFromInvitation(id: string) {
  invitation.value = (
    await api<{ invitation: InboundInvitation }>(`/app/invitations/${encodeURIComponent(id)}`)
  ).invitation;
  form.duration_min = invitation.value.duration_min ?? form.duration_min;
  form.purpose = invitation.value.subject ?? "";
  // Expéditeur non authentifié (usurpation possible, revue sécurité 5d3c081) : aucun invité prérempli ; l'hôte ajoute
  // lui-même chaque invité proposé, un par un, après l'avertissement.
  if (invitation.value.authenticated && invitation.value.visitors.length)
    visitors.value = invitation.value.visitors.map((v) => guestFrom(v));
  applyInvitationTime();
}
function guestFrom(v: { name: string | null; email: string }) {
  return {
    ...splitName(v.name, v.email),
    company: "",
    email: v.email,
    phone: "",
    locale: data.value?.default_locale ?? "",
  };
}
const confirmedGuests = ref<string[]>([]);
const proposedGuests = computed(() =>
  invitation.value && !invitation.value.authenticated
    ? invitation.value.visitors.filter((v) => !confirmedGuests.value.includes(v.email))
    : [],
);
function confirmGuest(v: { name: string | null; email: string }) {
  confirmedGuests.value = [...confirmedGuests.value, v.email];
  const blank =
    visitors.value.length === 1 && !visitors.value[0].last_name.trim() && !visitors.value[0].email.trim();
  visitors.value = blank ? [guestFrom(v)] : [...visitors.value, guestFrom(v)];
}
watch(() => form.site, applyInvitationTime);
// VIS-16 : type à approuver alors qu'aucun approbateur n'a d'adresse e-mail.
const approvalUnreachable = computed(
  () =>
    data.value?.approvers_reachable === false &&
    data.value.visitor_types.find((v) => v.public_id === form.visitor_type)?.requires_approval === true,
);
async function save() {
  error.value = null;
  fields.value = {};
  try {
    const day = form.date;
    const result = await api<{ approval_notice?: string; scheduled_in_past?: boolean }>("/app/visits", {
      method: "POST",
      body: JSON.stringify({
        visit: {
          site: form.site,
          visitor_type: form.visitor_type,
          scheduled_at: `${form.date} ${form.time}`,
          duration_min: form.duration_min,
          purpose: form.purpose,
          host: form.host || undefined,
          participants_count: group.value ? form.participants_count : undefined,
          announce: form.announce,
          announcement_title: form.announce ? form.announcement_title : undefined,
          announcement_audience: form.announce ? form.announcement_audience : undefined,
        },
        // ADM-13 : la langue part si elle a été choisie (ou reprise du carnet) ; sinon le serveur prend celle mémorisée.
        visitors: visitors.value
          .filter((v) => v.last_name.trim())
          .map(({ locale_set, ...v }) => ({ ...v, locale: locale_set ? v.locale : undefined })),
        recurrence: recurrence.freq ? { ...recurrence } : undefined,
        invitation: invitation.value?.id,
        confirmed_guests: confirmedGuests.value,
      }),
    });
    // Aucun approbateur joignable : la phrase du serveur suit « Visite enregistrée. ».
    // Visite datée d'un jour passé (le serveur en juge) : « Visite enregistrée. » le redit sur la liste.
    const past = result?.scheduled_in_past
      ? t("app.visits.saved_past", { date: pastDayLabel(day, locale.value) })
      : null;
    setPendingNotice([t("app.visits.saved"), past, result?.approval_notice].filter(Boolean).join(" "));
    await router.push("/visits");
  } catch (e) {
    const payload = (e as { payload?: { fields?: Record<string, string> } }).payload;
    fields.value = payload?.fields ?? {};
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
async function load() {
  try {
    data.value = await api<VisitFormData>("/app/visits/new");
    clock.value = serverClock(data.value.server_time);
    form.site = (data.value.sites.find((s) => s.default) ?? data.value.sites[0])?.public_id ?? "";
    form.visitor_type = data.value.visitor_types[0]?.public_id ?? "";
    // Date par défaut = AUJOURD'HUI dans le fuseau du site choisi (retour d'Axionyx 29/11 : « demain » par défaut plaçait la
    // visite du scénario au lendemain, absente du registre du jour). Date murale AAAA-MM-JJ par lib/zoned (seule source
    // de formatage) ; sans fuseau de site, celui de l'entité, jamais celui du navigateur.
    const siteZone = data.value.sites.find((s) => s.public_id === form.site)?.time_zone || appTimeZone();
    form.date = wallClockInZone(new Date().toISOString(), siteZone).date;
    for (const v of visitors.value) v.locale ||= data.value.default_locale ?? "";
    if (typeof route.query.invitation === "string") await prefillFromInvitation(route.query.invitation);
    // « Réutiliser » depuis le carnet (VIS-10) : la fiche est reprise telle quelle par son identifiant public.
    if (typeof route.query.visitor === "string") {
      const { visitor } = await api<{ visitor: VisitorBookRow }>(
        `/app/visitors/${encodeURIComponent(route.query.visitor)}`,
      );
      visitors.value = [
        {
          public_id: visitor.public_id,
          salutation: visitor.salutation ?? "",
          first_name: visitor.first_name ?? "",
          last_name: visitor.last_name,
          company: visitor.company ?? "",
          email: visitor.email ?? "",
          phone: visitor.phone ?? "",
          locale: visitor.locale || data.value.default_locale || "",
          locale_set: !!visitor.locale,
        },
      ];
    }
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="visit-new">
    <h1>{{ t("app.visits.new") }}</h1>
    <!-- not-found : « Réutiliser » une fiche hors du carnet (anonymisée, ou d'un autre carnet) dit « introuvable » sans dire
         si elle existe (acquis du lot 3 ; observation du contrôle qualité du 28/11), le formulaire reste utilisable. -->
    <LoadFailed v-if="loadError" :error="loadError" not-found @retry="load" />
    <!-- Installation neuve (constat c) : sans type de visiteur, aucune visite ne peut être
         enregistrée ; l'écran le dit au lieu d'un formulaire au choix vide. Le lien vers l'écran des types n'apparaît
         que pour qui peut les gérer (le serveur en juge : visitor_types_manageable). -->
    <div
      v-if="data && !data.visitor_types.length"
      class="flash flash--warning"
      role="status"
      data-testid="no-visitor-types"
    >
      <!-- Texte puis lien dessous, dans une seule colonne (geste 390 px du 09/12 : le lien était écrasé à droite). -->
      <div class="flash__body">
        <p>{{ t("app.visits.no_visitor_types") }}</p>
        <RouterLink
          v-if="data.visitor_types_manageable"
          class="button"
          to="/admin/visitor_types"
          data-testid="no-visitor-types-link"
        >
          {{ t("app.visits.create_visitor_type") }}
        </RouterLink>
      </div>
    </div>
    <form v-if="data && data.visitor_types.length" class="form" @submit.prevent="save">
      <div class="field">
        <label for="visit-site">{{ t("app.visits.site") }}</label>
        <select id="visit-site" v-model="form.site" required>
          <option v-for="site in data.sites" :key="site.public_id" :value="site.public_id">
            {{ site.name }}
          </option>
        </select>
      </div>
      <div class="field">
        <label for="visit-type">{{ t("app.visits.type") }}</label>
        <select
          id="visit-type"
          v-model="form.visitor_type"
          required
          :aria-describedby="approvalUnreachable ? 'visit-type-approval' : undefined"
        >
          <option v-for="type in data.visitor_types" :key="type.public_id" :value="type.public_id">
            {{ type.name }}
          </option>
        </select>
        <p
          v-if="approvalUnreachable"
          id="visit-type-approval"
          class="flash flash--warning"
          role="status"
          data-testid="approval-unreachable"
        >
          {{ t("app.visits.approval_unreachable_choice") }}
        </p>
      </div>
      <div class="field">
        <label for="visit-date">{{ t("app.visits.date") }}</label>
        <input
          id="visit-date"
          v-model="form.date"
          type="date"
          required
          :aria-describedby="pastDate ? 'visit-past-date' : undefined"
        />
        <p
          v-if="pastDate"
          id="visit-past-date"
          class="flash flash--warning"
          role="status"
          data-testid="visit-past-date"
        >
          {{ t("app.visits.past_date", { date: pastDate }) }}
        </p>
      </div>
      <div class="field">
        <label for="visit-time">{{ t("app.visits.time", { zone }) }}</label>
        <input id="visit-time" v-model="form.time" type="time" required />
        <p v-if="fields.scheduled_at" class="flash flash--alert">{{ fields.scheduled_at }}</p>
      </div>
      <div class="field">
        <label for="visit-duration">{{ t("app.visits.duration") }}</label>
        <input
          id="visit-duration"
          v-model.number="form.duration_min"
          type="number"
          min="5"
          max="1440"
          step="5"
        />
      </div>
      <div class="field">
        <label for="visit-purpose">{{ t("app.visits.purpose") }}</label>
        <input id="visit-purpose" v-model="form.purpose" maxlength="500" />
      </div>
      <label class="check">
        <input v-model="form.announce" type="checkbox" name="announce" />
        {{ t("app.visits.announce") }}
      </label>
      <div v-if="form.announce" class="field">
        <label for="visit-announcement">{{ t("app.visits.announcement_title") }}</label>
        <input id="visit-announcement" v-model="form.announcement_title" maxlength="150" />
        <p class="muted">{{ t("app.visits.announcement_hint") }}</p>
        <label for="visit-audience">{{ t("app.visits.announcement_audience") }}</label>
        <input id="visit-audience" v-model="form.announcement_audience" maxlength="120" />
        <p class="muted">{{ t("app.visits.announcement_audience_hint") }}</p>
      </div>
      <div v-if="group" class="field">
        <label for="visit-participants">{{ t("app.visits.participants_label") }}</label>
        <input
          id="visit-participants"
          v-model.number="form.participants_count"
          type="number"
          min="1"
          max="500"
        />
      </div>
      <fieldset data-testid="recurrence">
        <legend>{{ t("app.visits.recurrence") }}</legend>
        <div class="field">
          <label for="visit-freq">{{ t("app.visits.frequency") }}</label>
          <select id="visit-freq" v-model="recurrence.freq">
            <option value="">{{ t("app.visits.once") }}</option>
            <option v-for="freq in ['daily', 'weekly', 'monthly']" :key="freq" :value="freq">
              {{ t(`app.visits.freqs.${freq}`) }}
            </option>
          </select>
        </div>
        <template v-if="recurrence.freq">
          <div class="field">
            <label for="visit-interval">{{ t("app.visits.interval") }}</label>
            <input id="visit-interval" v-model.number="recurrence.interval" type="number" min="1" max="12" />
          </div>
          <div class="field">
            <label for="visit-until">{{ t("app.visits.until") }}</label>
            <input id="visit-until" v-model="recurrence.until" type="date" required />
            <p v-if="fields.recurrence_until || fields.recurrence" class="flash flash--alert">
              {{ fields.recurrence_until ?? fields.recurrence }}
            </p>
          </div>
          <label v-if="recurrence.freq === 'daily'" class="check">
            <input v-model="recurrence.weekdays_only" type="checkbox" /> {{ t("app.visits.weekdays_only") }}
          </label>
          <p v-if="seriesSummary" role="status" data-testid="recurrence-summary">
            {{ seriesSummary }}
          </p>
        </template>
      </fieldset>
      <fieldset>
        <legend>{{ t("app.visits.host") }}</legend>
        <div v-if="!data.host_choice && data.delegators?.length" class="field" data-testid="host-delegated">
          <label for="visit-host-for">{{ t("app.visits.host_for") }}</label>
          <select id="visit-host-for" v-model="form.host">
            <option value="">{{ data.me.name }}</option>
            <option v-for="person in data.delegators" :key="person.login" :value="person.login">
              {{ person.name }}
            </option>
          </select>
          <p v-if="fields.host" class="flash flash--alert">{{ fields.host }}</p>
        </div>
        <p v-else-if="!data.host_choice" data-testid="host-locked">{{ data.me.name }}</p>
        <template v-else>
          <p data-testid="host-chosen">{{ hostName || data.me.name }}</p>
          <VisitHostPicker input-id="visit-host" @pick="pickHost" />
          <p v-if="fields.host" class="flash flash--alert">{{ fields.host }}</p>
        </template>
      </fieldset>
      <div
        v-if="invitation && !invitation.authenticated"
        class="flash flash--alert"
        role="alert"
        data-testid="invitation-unauthenticated"
      >
        <p>{{ t("app.invitations.unauthenticated_banner") }}</p>
        <ul v-if="proposedGuests.length" class="list">
          <li v-for="guest in proposedGuests" :key="guest.email" data-testid="proposed-guest">
            {{ guest.name ?? guest.email }} &lt;{{ guest.email }}&gt;
            <button type="button" class="button button--small" @click="confirmGuest(guest)">
              {{ t("app.invitations.add_guest") }}
            </button>
          </li>
        </ul>
      </div>
      <fieldset data-testid="visitors">
        <legend>{{ t("app.visits.visitors") }}</legend>
        <div v-for="(visitor, index) in visitors" :key="index" class="visitor-row">
          <!-- Libellé visible sur chaque champ (ordre d'Axionyx du 28/11 : texte indicatif seul, effacé à
               la saisie) ; e-mail en colonne large (adresse entière lisible). -->
          <!-- V2-4 : civilité, liste fermée (Madame, Monsieur) ou rien, jamais devinée. -->
          <div class="visitor-field visitor-field--salutation">
            <label :for="`visitor-${index}-salutation`">{{ t("app.visits.salutation") }}</label>
            <select
              :id="`visitor-${index}-salutation`"
              v-model="visitor.salutation"
              :disabled="!!visitor.public_id"
            >
              <option value="">{{ t("app.visits.salutations.none") }}</option>
              <option value="ms">{{ t("app.visits.salutations.ms") }}</option>
              <option value="mr">{{ t("app.visits.salutations.mr") }}</option>
            </select>
          </div>
          <div class="visitor-field visitor-field--first_name">
            <label :for="`visitor-${index}-first_name`">{{ t("app.visits.first_name") }}</label>
            <input
              :id="`visitor-${index}-first_name`"
              v-model="visitor.first_name"
              :readonly="!!visitor.public_id"
              :aria-label="t('app.visits.first_name')"
            />
          </div>
          <div class="visitor-field visitor-field--last_name">
            <label :for="`visitor-${index}-last_name`">{{ t("app.visits.last_name") }}</label>
            <input
              :id="`visitor-${index}-last_name`"
              v-model="visitor.last_name"
              :readonly="!!visitor.public_id"
              :required="index === 0"
              :aria-label="t('app.visits.last_name')"
            />
          </div>
          <div class="visitor-field visitor-field--company">
            <label :for="`visitor-${index}-company`">{{ t("app.visits.company") }}</label>
            <input
              :id="`visitor-${index}-company`"
              v-model="visitor.company"
              :readonly="!!visitor.public_id"
              :aria-label="t('app.visits.company')"
            />
          </div>
          <div class="visitor-field visitor-field--email">
            <label :for="`visitor-${index}-email`">{{ t("app.visits.email") }}</label>
            <input
              :id="`visitor-${index}-email`"
              v-model="visitor.email"
              :readonly="!!visitor.public_id"
              type="email"
              :aria-label="t('app.visits.email')"
            />
          </div>
          <div class="visitor-field visitor-field--phone">
            <label :for="`visitor-${index}-phone`">{{ t("app.visits.phone") }}</label>
            <input
              :id="`visitor-${index}-phone`"
              v-model="visitor.phone"
              :readonly="!!visitor.public_id"
              type="tel"
              :aria-label="t('app.visits.phone')"
            />
          </div>
          <div v-if="data.locales?.length" class="visitor-field visitor-field--locale">
            <label :for="`visitor-${index}-locale`">{{ t("app.visits.visitor_locale") }}</label>
            <select
              :id="`visitor-${index}-locale`"
              v-model="visitor.locale"
              aria-describedby="visitor-locale-hint"
              data-testid="visitor-locale"
              @change="visitor.locale_set = true"
            >
              <option v-for="code in data.locales" :key="code" :value="code">
                {{ t(`app.visits.locale_names.${code}`) }}
              </option>
            </select>
          </div>
          <button
            v-if="visitors.length > 1"
            type="button"
            class="link visitor-row__remove"
            @click="removeVisitor(index)"
          >
            {{ t("app.remove") }}
          </button>
        </div>
        <p v-if="data.locales?.length" id="visitor-locale-hint" class="muted">
          {{ t("app.visits.visitor_locale_hint") }}
        </p>
        <button type="button" class="link" @click="addVisitor">{{ t("app.visits.add_visitor") }}</button>
        <div class="field" data-testid="import">
          <label for="visit-import">{{ t("app.visits.import.label") }}</label>
          <FileInput id="visit-import" accept=".csv,.xlsx,text/csv" @change="importFile" />
          <a class="button button--ghost button--small" href="/app/visits/import_template">{{
            t("app.visits.import.template")
          }}</a>
          <p v-if="importMessage" role="status" class="muted" data-testid="import-message">
            {{ importMessage }}
          </p>
          <ul v-if="importErrors.length" class="flash flash--alert" data-testid="import-errors">
            <li v-for="issue in importErrors" :key="issue.line">
              {{ t("app.visits.import.line", { line: issue.line }) }} :
              {{ Object.values(issue.fields).join(", ") }}
            </li>
          </ul>
        </div>
      </fieldset>
      <button type="submit" class="button">{{ t("app.visits.create") }}</button>
      <!-- Refus à côté du bouton (il n'était qu'en haut du formulaire, hors de vue) ; le succès
           mène à la liste des visites, qui l'annonce. -->
      <p v-if="error" role="alert" class="flash flash--alert" data-testid="save-error">{{ error }}</p>
    </form>
  </section>
</template>
