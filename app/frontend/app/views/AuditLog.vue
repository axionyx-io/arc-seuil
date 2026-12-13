<script setup lang="ts">
import { formatInAppZone, formatWallDate } from "@/lib/datetime";
// Règles d'affichage partagées avec l'export CSV du serveur (AuditDetailsText) : une seule source.
import auditRules from "@/app/audit_rules.json";
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import Pager from "@/app/components/Pager.vue";
import { computed, onMounted, reactive, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import type { AuditLogData } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
import { groupName } from "@/lib/ldapDn";
// Journal d'audit de l'entité (ADM-10) : l'administrateur voit tout, la sécurité ses propres actions (le serveur
// filtre) ; filtres compte, action (exacte ou famille), période ; export CSV et vérification de la chaîne réservés à
// l'administrateur.
const { t, te, locale } = useI18n();
const filters = reactive({ actor: "", action_name: "", from: "", to: "", automatic: "" });
const page = ref(1);
const data = ref<AuditLogData | null>(null);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais « Aucun événement » ni
// les lignes d'un filtre précédent (les filtres restent, pour relancer).
const loadError = ref<unknown>(null);
const chain = ref<{ ok: boolean; count: number } | null>(null);
const families = computed(() =>
  [...new Set((data.value?.actions ?? []).map((a) => `${a.split(".")[0]}.`))].sort(),
);
function query() {
  const q = new URLSearchParams({ page: String(page.value) });
  for (const [key, value] of Object.entries(filters)) if (value) q.set(key, value);
  return q;
}
const exportUrl = computed(() => {
  const q = query();
  q.delete("page");
  return `/app/audit_events.csv?${q.toString()}`;
});
async function load() {
  try {
    data.value = await api<AuditLogData>(`/app/audit_events?${query().toString()}`);
    loadError.value = null;
  } catch (e) {
    if (data.value) data.value = { ...data.value, events: [], more: false };
    loadError.value = e;
  }
}
async function verify() {
  try {
    chain.value = await api<{ ok: boolean; count: number }>("/app/audit_events/verification");
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
function refilter() {
  page.value = 1;
  void load();
}
function when(iso: string) {
  return formatInAppZone(iso, locale.value, {
    dateStyle: "short",
    timeStyle: "medium",
  });
}
// Libellé lisible d'une famille d'actions (« visit. » → « Visites — toutes les actions »), la clé en infobulle
// (refonte visuelle 27/11, point 21 : le filtre affichait « api_token.* »).
function familyLabel(family: string) {
  const key = `app.audit.family_labels.${family.replace(/\.$/, "")}`;
  return t("app.audit.family_option", { family: te(key) ? t(key) : family });
}
// Libellé lisible de l'action (catalogue fermé, FR/DE/EN), la clé technique en infobulle (audit neutre du 26/11).
function actionLabel(action: string) {
  const key = `app.audit.labels.${action.replaceAll(".", "_")}`;
  return te(key) ? t(key) : action;
}
// Détails « champ : valeur » séparés par « · », sans accolades ni guillemets JSON ; oui/non et protocoles connus en
// clair (point 21 du 27/11 : « enabled : true », « source : ldap »).
const PROTOCOLS: Record<string, string> = auditRules.protocols;
// Tour du CDC du 28/11 (lot B, B4) : clés booléennes dont la valeur peut arriver en 0/1 (oui/non, jamais « 0 »).
const BOOLEAN_KEYS = new Set(auditRules.boolean_keys);
// Repères techniques du journal, jamais affichés : session d'une lecture inter-entités regroupée (lot C). Les
// valeurs codées sont toutes libellées par le catalogue : plus de liste VALUE_KEYS (fusion du lot C).
const INTERNAL_KEYS = new Set(auditRules.internal_keys);
// Identifiant interne (public_id) : jamais à l'écran ; un site de l'entité est nommé (site_names du serveur), tout autre
// identifiant est omis (B4 : « Site : <identifiant interne> »).
const INTERNAL_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function siteName(v: unknown): string | undefined {
  return typeof v === "string" ? data.value?.site_names?.[v] : undefined;
}
function hidden(v: unknown): boolean {
  if (typeof v === "string") return INTERNAL_ID.test(v) && !siteName(v);
  if (Array.isArray(v)) return v.length > 0 && v.every(hidden);
  return false;
}
// Clés propres à l'entité citées comme valeur (rôle personnalisé, demande de document, point, tâche) : nommées par le
// serveur (value_names), par champ (garde systémique du Journal, contrôle d'Axionyx du 28/11, 19h48).
type ValueNames = Record<string, Record<string, string>>;
function detailValue(
  v: unknown,
  key = "",
  keyLabels: Record<string, string> = {},
  valueNames: ValueNames = {},
): string {
  if (v === true) return t("app.audit.value_yes");
  if (v === false) return t("app.audit.value_no");
  if (BOOLEAN_KEYS.has(key) && (v === 1 || v === 0))
    return t(v ? "app.audit.value_yes" : "app.audit.value_no");
  // Groupe de l'annuaire : son nom lisible, jamais le DN brut (28/11) ; l'export garde le DN.
  if (key === "group" && typeof v === "string") return groupName(v);
  const named = siteName(v);
  if (named) return named;
  if (key === "visitor_type" && typeof v === "string" && data.value?.visitor_type_names?.[v])
    return data.value.visitor_type_names[v];
  if ((typeof v === "string" || typeof v === "number") && valueNames[key]?.[String(v)])
    return valueNames[key][String(v)];
  if (v === null || v === undefined || v === "") return "—";
  // Relecture d'Axionyx du 28/11 : valeurs composées en clair (« Ancien SA → Nouveau SA », « Champs modifiés : Nom »,
  // « Entités : 2 », « Portée : urgence »), jamais « from:…,to:… » ni des identifiants internes.
  if (Array.isArray(v)) {
    if (key === "tenants") return String(v.length);
    if (key === "fields") return v.map((item) => fieldLabel(String(item))).join(", ");
    return (
      v
        .filter((item) => !hidden(item))
        // Élément d'un tableau : résolu par la clé du tableau (« Permissions : Gérer les rôles »).
        .map((item) => detailValue(item, key, keyLabels, valueNames))
        .join(", ")
    );
  }
  if (typeof v === "object") {
    const entries = Object.entries(v as Record<string, unknown>);
    // Objet vide (rapport sans point de rassemblement pointé) : « — », jamais un libellé suivi de rien.
    if (entries.length === 0) return "—";
    if (entries.length === 2 && "from" in (v as object) && "to" in (v as object)) {
      const { from, to } = v as { from: unknown; to: unknown };
      return `${detailValue(from, key, keyLabels, valueNames)} → ${detailValue(to, key, keyLabels, valueNames)}`;
    }
    return (
      entries
        .filter(([, item]) => !hidden(item))
        // Clé nommée par le serveur (point de rassemblement d'un rapport d'évacuation) avant le nom de champ.
        .map(
          ([k, item]) =>
            `${keyLabels[k] ?? fieldLabel(k)}${t("app.audit.field_separator")}${detailValue(item, k, keyLabels, valueNames)}`,
        )
        .join(", ")
    );
  }
  if (key === "scope" && te(`app.audit.scope_values.${String(v)}`))
    return t(`app.audit.scope_values.${String(v)}`);
  // Toute valeur codée d'un champ (catalogue de app/audit_catalog.json) : son libellé.
  if (te(`app.audit.values.${key}.${String(v)}`)) return t(`app.audit.values.${key}.${String(v)}`);
  // Motif tiré d'une classe d'erreur inconnue du catalogue (« TimeoutError ») : « Erreur technique », jamais le nom.
  if ((key === "reason" || key === "error") && typeof v === "string" && /^[A-Z][A-Za-z]+$/.test(v))
    return t("app.audit.technical_error");
  // Statut HTTP construit (« http_502 », « failed_http_401 ») : « Erreur HTTP 502 », jamais le code.
  const http = /^(?:failed_)?http_(\d{3})$/.exec(String(v));
  if (http) return t("app.audit.http_error", { status: http[1] });
  // Horodatage ISO (« failing_since ») : dans le fuseau de l'application, comme la colonne « Quand ».
  if (typeof v === "string" && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/.test(v)) return when(v);
  // Date seule (« cutoff » d'une purge : 2025-11-28) : au format de la langue, jamais l'ISO brut (contrôle du 28/11).
  if (typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v))
    return formatWallDate(v, locale.value, { year: "numeric", month: "short", day: "numeric" });
  // Modèle d'e-mail (« visitor_mailer.invitation ») : son libellé de l'écran « Envois ».
  const template = `app.notifications.templates.${String(v).replace(".", "_")}`;
  // Gabarit d'envoi : e-mails, SMS (« sms.wifi ») et Teams (« teams.visitor_arrived ») compris (robot du 28/11).
  if (/^[a-z_]+\.[a-z_]+$/.test(String(v)) && te(template)) return t(template);
  // Permission (« roles.manage ») et évènement de webhook (« visit.created ») : libellés des écrans Rôles et Webhooks.
  if (/^[a-z_]+\.[a-z_]+$/.test(String(v))) {
    const code = String(v).replaceAll(".", "_");
    if (te(`app.permissions.${code}`)) return t(`app.permissions.${code}`);
    if (te(`app.webhooks.event_names.${code}`)) return t(`app.webhooks.event_names.${code}`);
  }
  return PROTOCOLS[String(v)] ?? String(v);
}
// Nom du champ dans la langue de l'écran (refonte visuelle du 27/11, point 21 : « evacuation_report », « data_type ») ;
// un champ futur sans libellé est au moins écrit en mots (« champ_futur » → « Champ futur »), jamais en snake_case.
function fieldLabel(key: string): string {
  const path = `app.audit.fields.${key}`;
  if (te(path)) return t(path);
  const words = key.replaceAll("_", " ").trim();
  return words.charAt(0).toUpperCase() + words.slice(1);
}
// Une borne agit sous son identifiant technique (« kiosk:<uuid> ») : affichée « Borne », jamais l'identifiant.
function actorLabel(actor: string | null | undefined): string {
  // Évènement sans acteur (historique d'avant le 28/11, écrit par un job) : « Système », jamais « — ».
  if (!actor) return t("app.audit.actors.system");
  if (actor.startsWith("kiosk:")) return t("app.audit.kiosk_actor");
  // Acteur technique (« scheduled_export », « mailbox »…) : nommé (robot du 28/11) ; un compte garde son identifiant.
  return te(`app.audit.actors.${actor}`) ? t(`app.audit.actors.${actor}`) : actor;
}
// Détail d'un évènement (B4) : identifiants internes omis ; « Champs modifiés » ne répète pas un champ déjà détaillé
// (« Nom · Nom : A → B ») et disparaît s'il ne reste rien ; un détail vide rend "" (pas de « après : » seul).
// Valeur codée propre à UNE action (démo V2 07/12, point 18 : « reason: cancelled » d'une publication annulée n'est pas
// une « visite annulée ») : app.audit.action_values.<action>.<champ>.<valeur> passe avant le libellé commun du champ.
function actionValue(action: string | undefined, key: string, v: unknown): string | undefined {
  if (!action || typeof v !== "string") return undefined;
  const path = `app.audit.action_values.${action}.${key}.${v}`;
  return te(path) ? t(path) : undefined;
}
function details(
  value: Record<string, unknown> | null,
  keyLabels: Record<string, string> = {},
  valueNames: ValueNames = {},
  action?: string,
) {
  if (!value) return "";
  return Object.entries(value)
    .map(([key, v]): [string, unknown] => {
      if (key === "fields" && Array.isArray(v)) return [key, v.filter((f) => !(String(f) in value))];
      return [key, v];
    })
    .filter(([key, v]) => !INTERNAL_KEYS.has(key) && !hidden(v) && !(Array.isArray(v) && v.length === 0))
    .map(([key, v]) => {
      // Retour arrière de la tablette : une phrase, « Retour à la version n°3 (publiée le …) »,
      // jamais « Du : 3 » ni un objet.
      if (key === "restored" && v && typeof v === "object" && "number" in v) {
        const r = v as { number: unknown; published_at?: unknown };
        return r.published_at
          ? t("app.audit.restored_version", { number: String(r.number), date: when(String(r.published_at)) })
          : t("app.audit.restored_version_undated", { number: String(r.number) });
      }
      // Clé d'un champ de formulaire ou d'un type (« first_name ») : le nom donné par le serveur (robot du 28/11).
      const named = (key === "key" || key === "from") && typeof v === "string" ? keyLabels[v] : undefined;
      // Séparateur de la langue (« Site : » en français, « Standort: », « Site: ») : contrôle d'Axionyx du 28/11.
      const own = actionValue(action, key, v);
      return `${fieldLabel(key)}${t("app.audit.field_separator")}${own ?? named ?? detailValue(v, key, keyLabels, valueNames)}`;
    })
    .join(" · ");
}
// Détail complet d'un évènement : « avant : … — après : … », toujours séparés, préfixe suivi d'une espace (robot du
// 28/11 : « nachher:E-Mail-Vorlage », « Tage : 365nachher: »). Une seule chaîne : jamais d'espace perdue entre balises.
function eventDetails(event: {
  action?: string;
  before: Record<string, unknown> | null;
  after: Record<string, unknown> | null;
  key_labels?: Record<string, string>;
  value_names?: ValueNames;
}): string {
  const parts: string[] = [];
  const before = details(event.before, event.key_labels, event.value_names, event.action);
  if (before) parts.push(`${t("app.audit.before")} ${before}`);
  const after = details(event.after, event.key_labels, event.value_names, event.action);
  if (after) parts.push(afterPrefix(event.after) ? `${t("app.audit.after")} ${after}` : after);
  return parts.join(" — ");
}
// « après : » devant un détail qui dit déjà avant → après (« Nom : Votre entreprise → Exemple Présenté SA ») était incohérent (relecture du
// PDF du 28/11, lot C) : le préfixe n'est écrit que si aucun champ n'est un couple avant → après.
function isChange(v: unknown): boolean {
  return (
    !!v &&
    typeof v === "object" &&
    !Array.isArray(v) &&
    Object.keys(v).length === 2 &&
    "from" in v &&
    "to" in v
  );
}
function afterPrefix(value: Record<string, unknown> | null): boolean {
  return !value || !Object.values(value).some(isChange);
}
watch(page, load);
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="audit-log">
    <h1>{{ t("app.audit.title") }}</h1>
    <p class="muted">{{ t("app.audit.intro") }}</p>
    <p v-if="data?.demo_restored" class="flash flash--notice" role="note" data-testid="audit-demo-restored">
      {{
        t("app.audit.demo_restored", {
          from: when(data.demo_restored.from),
          to: when(data.demo_restored.to),
        })
      }}
    </p>
    <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <form v-if="data" class="filters" @submit.prevent="refilter">
      <label>
        {{ t("app.audit.actor") }}
        <input v-model="filters.actor" name="actor" autocomplete="off" />
      </label>
      <label>
        {{ t("app.audit.action") }}
        <select v-model="filters.action_name" name="action_name" @change="refilter">
          <option value="">{{ t("app.registry.all") }}</option>
          <optgroup :label="t('app.audit.families')">
            <option v-for="f in families" :key="f" :value="f" :title="`${f}*`">{{ familyLabel(f) }}</option>
          </optgroup>
          <optgroup :label="t('app.audit.actions')">
            <option v-for="a in data.actions" :key="a" :value="a">{{ actionLabel(a) }}</option>
          </optgroup>
        </select>
      </label>
      <label>
        {{ t("app.audit.from") }}
        <input v-model="filters.from" type="date" name="from" @change="refilter" />
      </label>
      <label>
        {{ t("app.audit.to") }}
        <input v-model="filters.to" type="date" name="to" @change="refilter" />
      </label>
      <label class="check">
        <input
          type="checkbox"
          name="automatic"
          :checked="filters.automatic === '1'"
          @change="
            filters.automatic = ($event.target as HTMLInputElement).checked ? '1' : '';
            refilter();
          "
        />
        {{ t("app.audit.automatic") }}
      </label>
      <button type="submit" class="button button--small">{{ t("app.audit.apply") }}</button>
      <p v-if="data.exportable" class="actions">
        <a
          v-if="filters.from && filters.to"
          class="button button--small"
          :href="exportUrl"
          download
          data-action="export"
          >{{ t("app.audit.export") }}</a
        >
        <span v-else class="muted">{{ t("app.audit.export_hint") }}</span>
        <button type="button" class="button button--small" data-action="verify" @click="verify">
          {{ t("app.audit.verify") }}
        </button>
      </p>
    </form>
    <p
      v-if="chain"
      :class="['flash', chain.ok ? 'flash--notice' : 'flash--alert']"
      role="status"
      data-testid="chain"
    >
      {{
        chain.ok ? t("app.audit.chain_ok", { count: chain.count }, chain.count) : t("app.audit.chain_broken")
      }}
    </p>
    <p v-if="data && !loadError && data.events.length === 0" class="muted">{{ t("app.audit.none") }}</p>
    <Pager
      v-if="data"
      v-model:page="page"
      :more="data.more"
      :count="data.events.length"
      :per-page="data.per_page"
    />
    <ScrollRegion v-if="data && data.events.length" :label="t('app.audit.title')">
      <table class="table" data-testid="audit-rows">
        <thead>
          <tr>
            <th>{{ t("app.audit.when") }}</th>
            <th>{{ t("app.audit.actor") }}</th>
            <th>{{ t("app.audit.action") }}</th>
            <th>{{ t("app.audit.details") }}</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="(event, index) in data.events" :key="index">
            <td>{{ when(event.occurred_at) }}</td>
            <td>{{ actorLabel(event.actor) }}</td>
            <td>
              <span :title="event.action">{{ actionLabel(event.action) }}</span>
            </td>
            <td class="small">{{ eventDetails(event) }}</td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
  </section>
</template>
