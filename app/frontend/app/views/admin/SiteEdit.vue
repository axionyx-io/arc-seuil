<script setup lang="ts">
import FileInput from "@/components/FileInput.vue";
import { SUPPORTED_LOCALES } from "@/lib/i18n";
import { computed, nextTick, onMounted, reactive, ref } from "vue";
import SiteSettingsCopy from "@/app/components/SiteSettingsCopy.vue";
import { useI18n } from "vue-i18n";
import { useRouter } from "vue-router";
import { ApiError, api, errorMessage } from "@/lib/api";
import { refusalLabel } from "@/lib/rich_text/refusal";
import { useSessionStore } from "@/app/stores/session";
import { AA, contrastRatio, formatRatio, HEX, onColor } from "@/lib/contrast";
import TranslationsField from "@/app/components/TranslationsField.vue";
import RichTranslationsField from "@/app/components/rich_text/RichTranslationsField.vue";
import { plainText, type RichDoc } from "@/lib/rich_text/schema";
import HostPicker from "@/app/components/HostPicker.vue";
import KioskThemePreview from "@/app/components/KioskThemePreview.vue";
import type { AssemblyPoint, HostRow, SiteDetail, SiteSettingsData, Translations } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import { goToRefusedField } from "@/lib/rich_text/go_to_refused";
import AdvancedKey from "@/app/components/AdvancedKey.vue";
// Paramétrage d'un site (ADM-02, ADM-03). Les champs du bâtiment ne sont modifiables que par l'entité
// principale du site (managed) ; les réglages propres à l'entité le sont toujours.
const props = defineProps<{ id: string }>();
const { t, locale: uiLocale } = useI18n();
// SEC-04 : changer le partage de la liste exige aussi watchlist.manage ; le serveur
// reste juge (SitePolicy#share_watchlist?).
const canShareWatchlist = computed(() => useSessionStore().can("watchlist.manage"));
const router = useRouter();
const creating = computed(() => props.id === "new");
const site = ref<SiteDetail | null>(null);
const error = ref<string | null>(null);
// Refus d'un texte riche, nommé par le serveur (champ, langue, longueur, limite) et affiché À CÔTÉ du champ (geste du
// 08/12 08h40, tranché par Axionyx à 08h43 ; WCAG 3.3.1).
const fieldErrors = ref<Record<string, string>>({});
// Revue de code nm-m1 : UNE seule alerte par refus (celle sous le champ) ; le bandeau du haut ne fait que pointer le champ.
// Libellés (champ + langue) de chaque champ refusé, dans l'ordre de la réponse.
const fieldLabels = ref<Record<string, string[]>>({});
// R2 (lot reliquat 09/12, alignement sur Studio › Textes, revue ap-m5) : le bandeau ne nomme que les champs encore
// refusés ; il disparaît quand le dernier est corrigé.
const fieldSummary = computed(() => {
  const labels = Object.keys(fieldErrors.value).flatMap((field) => fieldLabels.value[field] ?? []);
  return labels.length ? t("app.admin.fields_to_fix", { fields: labels.join(", ") }, labels.length) : null;
});
// Réserve (a) du geste du 08/12 08h53 (tranchée par Axionyx à 08h54) : le champ refusé est amené à l'écran, sur
// l'onglet de la langue refusée, et reçoit le focus ; le bandeau est un lien vers lui (le message sous les consignes
// restait 3 500 px plus haut, hors de vue).
const refusedFields = ref<FieldRefusal[]>([]);
// Le bandeau mène au premier champ ENCORE refusé (un champ corrigé n'est plus une cible).
const refused = computed(() => refusedFields.value.find((f) => fieldErrors.value[f.field]) ?? null);
// R2 : le message de refus d'un champ tombe dès qu'on le corrige, pas au prochain enregistrement (comme Studio › Textes).
function editText(field: string) {
  if (!(field in fieldErrors.value)) return;
  const rest = { ...fieldErrors.value };
  delete rest[field];
  fieldErrors.value = rest;
}
async function goToRefused() {
  const target = refused.value;
  // Curseur au début pour un texte trop long seulement (revue gt-m2).
  if (target) await goToRefusedField(domName(target.field), target.locale, target.code === "too_long");
}
type FieldRefusal = { field: string; locale?: string | null; code?: string; count?: number; max?: number };
const TEXT_LABELS: Record<string, string> = {
  welcome: "app.admin.welcome",
  farewell: "app.admin.farewell",
  waiting_area: "app.admin.waiting_area",
  instructions: "app.admin.instructions",
  badge_instructions: "app.admin.badge_instructions",
};
// r2-m2 : le refus du lieu d'attente d'une ENTRÉE suit l'entrée (identifiant d'écran stable), plus son
// rang : le serveur nomme le champ par le rang envoyé (« entrance_waiting_<n> »), traduit ici en « entrance_waiting@<uid> »
// avec les entrées telles qu'envoyées ; retirer une entrée au-dessus ne déplace plus le refus sur une autre.
const ENTRANCE_FIELD = /^entrance_waiting_(\d+)$/;
function entranceErrorKey(entrance: EntranceDraft): string {
  return `entrance_waiting@${entrance.uid}`;
}
// Nom du champ à l'écran (ids, data-testid du RichTranslationsField) : celui de l'entrée à son rang ACTUEL.
function domName(field: string): string {
  if (!field.startsWith("entrance_waiting@")) return field;
  const index = entrances.value.findIndex((e) => entranceErrorKey(e) === field);
  return `entrance_waiting_${index}`;
}
function removeEntrance(index: number) {
  const [removed] = entrances.value.splice(index, 1);
  if (removed) editText(entranceErrorKey(removed)); // refus d'une entrée retirée : plus rien à corriger
}
// r2-m3 : l'entrée refusée a pu être retirée PENDANT la requête ; son refus est alors ignoré (ni message,
// ni bandeau, ni lien vers un champ absent). Compte des refus ignorés de la dernière réponse.
let goneRefusals = 0;
function sentEntrance(field: string, sent: EntranceDraft[]): EntranceDraft | undefined {
  const index = ENTRANCE_FIELD.exec(field)?.[1];
  return index === undefined ? undefined : sent[Number(index)];
}
function stillShown(entrance: EntranceDraft): boolean {
  return entrances.value.some((e) => e.uid === entrance.uid);
}
function refusals(e: unknown, sent: EntranceDraft[]): Record<string, string> {
  goneRefusals = 0;
  if (!(e instanceof ApiError) || e.status !== 422) return {};
  const payload = e.payload as { fields?: FieldRefusal[]; details?: string[] } | null;
  const number = new Intl.NumberFormat(uiLocale.value);
  return Object.fromEntries(
    (payload?.fields ?? [])
      .filter((f) => TEXT_LABELS[f.field] || f.field.startsWith("entrance_waiting_"))
      .filter((f) => {
        const entrance = sentEntrance(f.field, sent);
        if (!entrance || stillShown(entrance)) return true;
        goneRefusals += 1;
        return false;
      })
      .map((answer) => {
        const entrance = sentEntrance(answer.field, sent);
        const f = entrance ? { ...answer, field: entranceErrorKey(entrance) } : answer;
        const key = TEXT_LABELS[f.field] ?? "app.admin.entrance_waiting_area";
        const label = refusalLabel(t(key), f.locale);
        (fieldLabels.value[f.field] ??= []).push(label);
        refusedFields.value.push(f);
        const message =
          f.code === "too_long" && f.count !== undefined && f.max !== undefined
            ? t("app.rich_text.field_too_long", {
                label,
                count: number.format(f.count),
                max: number.format(f.max),
              })
            : payload?.details?.length
              ? `${label} : ${payload.details.join(" ")}`
              : t("app.rich_text.field_refused", { label }); // jamais « libellé : » vide (revue ap-m5)
        return [f.field, message];
      }),
  );
}
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const saved = ref(false);
const locales = SUPPORTED_LOCALES; // langues = fichiers présents (KIO-02, lib/i18n.ts)
const PLANS = ["access_plan", "parking_plan"] as const;
const THEME_ASSETS = ["logo", "logo_alt", "background"] as const;
type PlanKind = (typeof PLANS)[number] | (typeof THEME_ASSETS)[number];
const zones =
  typeof Intl.supportedValuesOf === "function" ? Intl.supportedValuesOf("timeZone") : ["Europe/Zurich"];
const building = reactive({ name: "", address: "", time_zone: "Europe/Zurich", auto_checkout_at: "" });
// Points de rassemblement du bâtiment (URG-03, Q-L2-8) : clé technique et libellés FR/DE/EN.
const assemblyPoints = ref<AssemblyPoint[]>([]);
// Entrées du bâtiment (ADM-16) : la première est l'entrée par défaut ; lieu d'attente et copie de l'avis d'arrivée.
interface EntranceDraft {
  // Identifiant d'écran (jamais envoyé) : stable tant que l'entrée est à l'écran, quel que soit son rang (r2-m2).
  uid: number;
  key: string;
  name_i18n: Translations;
  // Éditeur riche (V2 point 15) : lieu d'attente de l'entrée en document SeuilDoc par langue.
  waiting_area_doc_i18n: Record<string, RichDoc | null>;
  notify_emails: string[];
  emails: string;
  // Clé stable : figée dès que l'entrée existe (les kiosques et les passages la citent) ; seul le nom se renomme.
  saved?: boolean;
}
const entrances = ref<EntranceDraft[]>([]);
let entranceUid = 0;
function addEntrance() {
  entrances.value.push({
    uid: (entranceUid += 1),
    // Clé jamais réutilisée (des passages portent encore une clé retirée) : suffixe aléatoire, jamais un compteur.
    key: `entree-${crypto.randomUUID().slice(0, 8)}`,
    name_i18n: { fr: "" },
    waiting_area_doc_i18n: {},
    notify_emails: [],
    emails: "",
  });
}
function addAssemblyPoint() {
  assemblyPoints.value.push({ key: `point-${assemblyPoints.value.length + 1}`, name_i18n: { fr: "" } });
}
const settings = reactive<{
  default_site: boolean;
  hosts_mode: SiteSettingsData["hosts_mode"];
  hosts: HostRow[];
  // Éditeur riche (V2 point 15) : textes du site en document SeuilDoc par langue.
  waiting_area: Record<string, RichDoc | null>;
  instructions: Record<string, RichDoc | null>;
  badge_instructions: Record<string, RichDoc | null>;
  welcome: Record<string, RichDoc | null>;
  farewell: Record<string, RichDoc | null>;
  primary: string;
  accent: string;
  policy_kinds: string[];
  shared_registry: boolean;
  shared_watchlist: boolean;
  access_control: boolean;
  badge_margin_min: number;
  default_access_profile: string;
  label_width_mm: number;
  label_height_mm: number;
  wifi_enabled: boolean;
  expected_only: boolean;
  reminder_enabled: boolean;
  reminder_at: string;
  overstay_alert: boolean;
  overstay_margin_min: number;
  parcel_reminder_hours: number;
  reception_email: string;
  employee_presence: boolean;
}>({
  employee_presence: false,
  parcel_reminder_hours: 24,
  reception_email: "",
  overstay_alert: true,
  overstay_margin_min: 30,
  reminder_enabled: true,
  reminder_at: "17:00",
  wifi_enabled: false,
  expected_only: false,
  label_width_mm: 62,
  label_height_mm: 100,
  shared_registry: false,
  shared_watchlist: false,
  access_control: false,
  badge_margin_min: 30,
  default_access_profile: "",
  policy_kinds: ["internal", "safety", "privacy"],
  default_site: false,
  hosts_mode: "all",
  hosts: [],
  waiting_area: {},
  instructions: {},
  badge_instructions: {},
  welcome: {},
  farewell: {},
  primary: "",
  accent: "",
});
// Wi-Fi invité sans contrôleur (Q2) : la phrase n'est jamais relue, seulement remplacée.
const wifiForm = reactive({ ssid: "", passphrase: "" });
// Phrase générée par Seuil (aléa cryptographique) : montrée une seule fois, EN ATTENTE ; elle ne devient active qu'à
// l'activation, une fois posée sur le réseau invité (G5 PC2). Boutons inactifs pendant l'appel (pas de double clic).
const generatedPassphrase = ref<string | null>(null);
const wifiBusy = ref(false);
// Retour des boutons Wi-Fi à côté d'eux (l'échec tombait en haut de la page).
const fb = useActionFeedback();
async function wifiCall<T>(path: string, success: string | null): Promise<T | null> {
  if (!site.value || wifiBusy.value) return null;
  const publicId = site.value.public_id;
  wifiBusy.value = true;
  try {
    return await fb.run(
      "wifi",
      () => api<T>(`/app/admin/sites/${publicId}/${path}`, { method: "POST" }),
      () => success,
    );
  } finally {
    wifiBusy.value = false;
  }
}
async function generatePassphrase() {
  const result = await wifiCall<{ passphrase: string }>("wifi_passphrase", null); // la phrase s'affiche
  if (result) generatedPassphrase.value = result.passphrase;
}
async function activatePassphrase() {
  const result = await wifiCall<{ wifi: { passphrase_set: boolean; passphrase_today: boolean } }>(
    "activate_wifi_passphrase",
    t("app.feedback.passphrase_activated"),
  );
  if (!result) return;
  generatedPassphrase.value = null;
  if (site.value?.wifi) site.value.wifi = { ...site.value.wifi, ...result.wifi };
}
const files = reactive<Record<PlanKind, File | null>>({
  access_plan: null,
  parking_plan: null,
  logo: null,
  logo_alt: null,
  background: null,
});
const removals = reactive<Record<PlanKind, boolean>>({
  access_plan: false,
  parking_plan: false,
  logo: false,
  logo_alt: false,
  background: false,
});
// Contraste du texte que le kiosque posera sur la couleur (blanc ou noir, ADR-0027), affiché pendant la saisie ; le
// serveur refuse sous 4,5:1 (refonte visuelle 27/11, point 22).
function contrast(hex: string): number | null {
  return HEX.test(hex) ? contrastRatio(hex, onColor(hex)) : null;
}
// Rapport et minimum écrits selon la langue (« 5,43:1 (au moins 4,5:1) » en français).
function contrastParams(hex: string): { ratio: string; minimum: string } {
  return { ratio: formatRatio(contrast(hex) ?? 0, uiLocale.value), minimum: formatRatio(AA, uiLocale.value) };
}
function inkKey(hex: string): string {
  return onColor(hex) === "#FFFFFF"
    ? "app.admin.kiosk_preview.ink_white"
    : "app.admin.kiosk_preview.ink_black";
}
// Aperçu en direct (point 22) : fichier choisi (pas encore envoyé) en adresse locale, sinon celui du site s'il n'est pas
// coché « Retirer ».
const pickedUrls = reactive<Record<"logo" | "background", string | null>>({ logo: null, background: null });
function previewAsset(kind: "logo" | "background"): string | null {
  if (pickedUrls[kind]) return pickedUrls[kind];
  return removals[kind] ? null : (site.value?.theme.assets[kind] ?? null);
}
const tenantName = computed(() => useSessionStore().tenant?.name ?? "");
const exosBadges = computed(() => useSessionStore().badgeMode === "exos");
const managed = computed(() => creating.value || site.value?.managed === true);
function fill(detail: SiteDetail) {
  site.value = detail;
  Object.assign(building, {
    name: detail.name,
    address: detail.address ?? "",
    time_zone: detail.time_zone,
    auto_checkout_at: detail.auto_checkout_at ?? "",
  });
  assemblyPoints.value = (detail.assembly_points ?? []).map((p) => ({
    key: p.key,
    name_i18n: { ...p.name_i18n },
  }));
  entrances.value = (detail.entrances ?? []).map((e) => ({
    uid: (entranceUid += 1),
    key: e.key,
    name_i18n: { ...e.name_i18n },
    waiting_area_doc_i18n: { ...(e.waiting_area_doc_i18n ?? {}) },
    notify_emails: [...(e.notify_emails ?? [])],
    emails: (e.notify_emails ?? []).join(", "),
    saved: true,
  }));
  Object.assign(settings, {
    default_site: detail.settings.default_site,
    hosts_mode: detail.settings.hosts_mode,
    hosts: detail.hosts,
    waiting_area: { ...(detail.settings.texts_doc?.waiting_area ?? {}) },
    instructions: { ...(detail.settings.texts_doc?.instructions ?? {}) },
    badge_instructions: { ...(detail.settings.texts_doc?.badge_instructions ?? {}) },
    welcome: { ...(detail.settings.texts_doc?.welcome ?? {}) },
    farewell: { ...(detail.settings.texts_doc?.farewell ?? {}) },
    primary: detail.settings.colors.primary ?? "",
    accent: detail.settings.colors.accent ?? "",
    policy_kinds: [...detail.settings.policy_kinds],
    shared_registry: detail.settings.shared_registry,
    shared_watchlist: detail.settings.shared_watchlist ?? false,
    access_control: detail.settings.access_control,
    badge_margin_min: detail.settings.badge_margin_min,
    default_access_profile: detail.settings.default_access_profile ?? "",
    label_width_mm: detail.settings.label_width_mm,
    label_height_mm: detail.settings.label_height_mm,
    wifi_enabled: detail.settings.wifi_enabled,
    expected_only: detail.settings.expected_only ?? false,
    reminder_enabled: detail.settings.reminder_enabled ?? true,
    reminder_at: detail.settings.reminder_at ?? "17:00",
    overstay_alert: detail.settings.overstay_alert ?? true,
    overstay_margin_min: detail.settings.overstay_margin_min ?? 30,
    parcel_reminder_hours: detail.settings.parcel_reminder_hours ?? 24,
    reception_email: detail.settings.reception_email ?? "",
    employee_presence: detail.settings.employee_presence ?? false,
  });
  wifiForm.ssid = detail.wifi?.ssid ?? "";
  wifiForm.passphrase = "";
  files.access_plan = files.parking_plan = files.logo = files.logo_alt = files.background = null;
  for (const kind of ["logo", "background"] as const) {
    if (pickedUrls[kind]) URL.revokeObjectURL(pickedUrls[kind]);
    pickedUrls[kind] = null;
  }
  removals.access_plan =
    removals.parking_plan =
    removals.logo =
    removals.logo_alt =
    removals.background =
      false;
}
// Aperçu du thème : accueil en texte brut tiré de chaque document (V2 point 15).
const welcomePlain = computed<Translations>(() =>
  Object.fromEntries(
    Object.entries(settings.welcome)
      .filter(([, doc]) => !!doc)
      .map(([locale, doc]) => [locale, plainText(doc as RichDoc).trim()]),
  ),
);
function payload() {
  const body: Record<string, unknown> = {
    settings: {
      default_site: settings.default_site,
      hosts_mode: settings.hosts_mode,
      policy_kinds: settings.policy_kinds,
      shared_registry: settings.shared_registry,
      shared_watchlist: settings.shared_watchlist,
      access_control: settings.access_control,
      badge_margin_min: settings.badge_margin_min,
      default_access_profile: settings.default_access_profile || null,
      label_width_mm: settings.label_width_mm,
      label_height_mm: settings.label_height_mm,
      wifi_enabled: settings.wifi_enabled,
      expected_only: settings.expected_only,
      reminder_enabled: settings.reminder_enabled,
      reminder_at: settings.reminder_at,
      overstay_alert: settings.overstay_alert,
      overstay_margin_min: settings.overstay_margin_min,
      parcel_reminder_hours: settings.parcel_reminder_hours,
      reception_email: settings.reception_email,
      employee_presence: settings.employee_presence,
      host_logins: settings.hosts.map((h) => h.login),
      // Contenu riche (V2 point 15) : le serveur tire le texte brut (settings.texts) de chaque document.
      texts_doc: {
        waiting_area: settings.waiting_area,
        instructions: settings.instructions,
        badge_instructions: settings.badge_instructions,
        welcome: settings.welcome,
        farewell: settings.farewell,
      },
      colors: Object.fromEntries(
        (["primary", "accent"] as const).filter((k) => settings[k]).map((k) => [k, settings[k]]),
      ),
    },
  };
  if (!creating.value && (wifiForm.ssid || wifiForm.passphrase))
    body.wifi = { ssid: wifiForm.ssid, passphrase: wifiForm.passphrase };
  if (managed.value)
    body.site = {
      ...building,
      auto_checkout_at: building.auto_checkout_at || null,
      assembly_points: assemblyPoints.value,
      entrances: entrances.value.map((e) => ({
        key: e.key,
        name_i18n: e.name_i18n,
        // Le serveur tire waiting_area_i18n (texte brut) du document.
        waiting_area_doc_i18n: e.waiting_area_doc_i18n,
        notify_emails: e.emails
          .split(",")
          .map((m) => m.trim())
          .filter(Boolean),
      })),
    };
  return body;
}
async function uploadPlans(publicId: string) {
  const form = new FormData();
  const kinds: PlanKind[] = managed.value ? [...PLANS, ...THEME_ASSETS] : [...THEME_ASSETS];
  for (const kind of kinds) {
    const file = files[kind];
    if (file) form.append(kind, file);
    if (removals[kind]) form.append(`remove_${kind}`, "1");
  }
  if ([...form.keys()].length === 0) return null;
  return (await api<{ site: SiteDetail }>(`/app/admin/sites/${publicId}`, { method: "PATCH", body: form }))
    .site;
}
// Enregistrement en cours (r2-m6 : fin de requête observable). r2-m8 : jamais `disabled`, qui ôtait le
// focus clavier au bouton ; aria-disabled et une garde contre un second envoi, le focus reste sur le bouton.
const saving = ref(false);
async function save() {
  if (saving.value) return;
  saving.value = true;
  error.value = null;
  fieldErrors.value = {};
  saved.value = false;
  let sent: EntranceDraft[] = [];
  try {
    sent = [...entrances.value]; // entrées dans l'ordre envoyé : le serveur nomme un refus par ce rang
    const path = creating.value ? "/app/admin/sites" : `/app/admin/sites/${props.id}`;
    let detail = (
      await api<{ site: SiteDetail }>(path, {
        method: creating.value ? "POST" : "PATCH",
        body: JSON.stringify(payload()),
      })
    ).site;
    detail = (await uploadPlans(detail.public_id)) ?? detail;
    fill(detail);
    saved.value = true;
    if (creating.value) await router.replace(`/admin/sites/${detail.public_id}`);
  } catch (e) {
    fieldLabels.value = {};
    refusedFields.value = [];
    fieldErrors.value = refusals(e, sent);
    if (refusedFields.value.length) {
      await nextTick();
      await goToRefused();
    } else if (goneRefusals) {
      // r2-m4 (Axionyx 19:15Z, couvre r2-m5) : une sauvegarde refusée se dit TOUJOURS. Refus d'une entrée retirée
      // entre-temps : le message général (common.save_failed, r2-m7), sans lien de champ.
      error.value = t("common.save_failed");
    } else error.value = errorMessage(e, t("common.error"), t("app.forbidden"), t("common.not_found"));
  } finally {
    saving.value = false;
  }
}
// Couleur montrée par le sélecteur : celle du site, sinon celle qui s'applique (thème du site : entité, puis produit).
function shownColor(key: "primary" | "accent"): string {
  return settings[key] || site.value?.theme.colors?.[key] || "#1f4e79";
}
function pick(kind: PlanKind, event: Event) {
  files[kind] = (event.target as HTMLInputElement).files?.[0] ?? null;
  if (kind === "logo" || kind === "background") {
    if (pickedUrls[kind]) URL.revokeObjectURL(pickedUrls[kind]);
    pickedUrls[kind] = files[kind] ? URL.createObjectURL(files[kind]) : null;
  }
}
async function load() {
  if (creating.value) return;
  try {
    fill((await api<{ site: SiteDetail }>(`/app/admin/sites/${props.id}`)).site);
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
onMounted(load);
</script>
<template>
  <section class="panel" data-testid="site-edit">
    <h1>{{ creating ? t("app.admin.new_site") : building.name }}</h1>
    <LoadFailed v-if="loadError" :error="loadError" not-found @retry="load" />
    <form v-if="creating || site" class="form" @submit.prevent="save">
      <fieldset :disabled="!managed">
        <legend>{{ t("app.admin.building") }}</legend>
        <p v-if="!managed" class="muted">{{ t("app.admin.shared_readonly") }}</p>
        <div class="field">
          <label for="site-name">{{ t("app.admin.site_name") }}</label>
          <input id="site-name" v-model="building.name" required maxlength="120" />
        </div>
        <div class="field">
          <label for="site-address">{{ t("app.admin.address") }}</label>
          <input id="site-address" v-model="building.address" maxlength="500" />
        </div>
        <div class="field">
          <label for="site-zone">{{ t("app.admin.time_zone") }}</label>
          <select id="site-zone" v-model="building.time_zone">
            <option v-for="zone in zones" :key="zone" :value="zone">{{ zone }}</option>
          </select>
        </div>
        <div class="field">
          <label for="site-checkout">{{ t("app.admin.auto_checkout_at") }}</label>
          <input id="site-checkout" v-model="building.auto_checkout_at" type="time" />
        </div>
        <fieldset data-testid="assembly-points">
          <legend>{{ t("app.admin.assembly_points") }}</legend>
          <div v-for="(point, index) in assemblyPoints" :key="index" class="field">
            <TranslationsField
              v-model="point.name_i18n"
              :name="`assembly_point_${index}`"
              :label="t('app.admin.assembly_point_name')"
              :locales="locales"
              :maxlength="80"
            />
            <!-- Identifiant du point (tiré automatiquement) : replié sous « Avancé ». -->
            <AdvancedKey
              :id="`assembly-point-key-${index}`"
              v-model="point.key"
              :label="t('app.admin.assembly_point_key')"
              :hint="t('app.admin.assembly_point_key_hint')"
              :maxlength="32"
            />
            <button type="button" class="link" @click="assemblyPoints.splice(index, 1)">
              {{ t("app.remove") }}
            </button>
          </div>
          <button type="button" class="link" @click="addAssemblyPoint">
            {{ t("app.admin.add_assembly_point") }}
          </button>
        </fieldset>
        <fieldset data-testid="entrances">
          <legend>{{ t("app.admin.entrances") }}</legend>
          <p class="muted">{{ t("app.admin.entrances_intro") }}</p>
          <div v-for="(entrance, index) in entrances" :key="entrance.uid" class="field">
            <TranslationsField
              v-model="entrance.name_i18n"
              :name="`entrance_${index}`"
              :label="t('app.admin.entrance_name')"
              :locales="locales"
              :maxlength="80"
            />
            <RichTranslationsField
              :model-value="entrance.waiting_area_doc_i18n"
              :name="`entrance_waiting_${index}`"
              :error="fieldErrors[entranceErrorKey(entrance)]"
              :label="t('app.admin.entrance_waiting_area')"
              :locales="locales"
              profile="short"
              context="site_text.waiting_area"
              @update:model-value="
                entrance.waiting_area_doc_i18n = $event;
                editText(entranceErrorKey(entrance));
              "
            />
            <!-- Identifiant de l'entrée (tiré au hasard, figé une fois enregistré) : replié sous « Avancé ». -->
            <AdvancedKey
              :id="`entrance-key-${index}`"
              v-model="entrance.key"
              :label="t('app.admin.entrance_key')"
              :hint="t('app.admin.entrance_key_hint')"
              :readonly="entrance.saved"
              :maxlength="32"
            />
            <label :for="`entrance-emails-${index}`">{{ t("app.admin.entrance_emails") }}</label>
            <input :id="`entrance-emails-${index}`" v-model="entrance.emails" type="text" />
            <button v-if="entrances.length > 1" type="button" class="link" @click="removeEntrance(index)">
              {{ t("app.remove") }}
            </button>
          </div>
          <button type="button" class="link" @click="addEntrance">{{ t("app.admin.add_entrance") }}</button>
        </fieldset>
        <div v-for="kind in PLANS" :key="kind" class="field">
          <label :for="`site-${kind}`">{{ t(`app.admin.${kind}`) }}</label>
          <p v-if="site?.plans[kind]" class="muted">
            <a :href="`/app/admin/sites/${site.public_id}/plan?kind=${kind}`">{{
              site.plans[kind]?.filename
            }}</a>
            <label class="check"
              ><input v-model="removals[kind]" type="checkbox" /> {{ t("app.remove") }}</label
            >
          </p>
          <FileInput
            :id="`site-${kind}`"
            accept="application/pdf,image/png,image/jpeg"
            @change="pick(kind, $event)"
          />
        </div>
      </fieldset>
      <fieldset>
        <legend>{{ t("app.admin.entity_settings") }}</legend>
        <label class="check">
          <input v-model="settings.default_site" type="checkbox" name="default_site" />
          {{ t("app.admin.default_site") }}
        </label>
        <!-- V2-13 : réglages du contrôle d'accès seulement en mode « Badge Exos » de l'entité. -->
        <fieldset v-if="exosBadges" data-testid="site-access-control">
          <legend>{{ t("app.admin.access_control") }}</legend>
          <label class="check">
            <input v-model="settings.access_control" type="checkbox" name="access_control" />
            {{ t("app.admin.access_control_active") }}
          </label>
          <div v-if="settings.access_control" class="field">
            <label for="badge-margin">{{ t("app.admin.badge_margin") }}</label>
            <input
              id="badge-margin"
              v-model.number="settings.badge_margin_min"
              type="number"
              min="0"
              max="240"
            />
          </div>
          <div v-if="settings.access_control" class="field">
            <label for="default-profile">{{ t("app.admin.default_access_profile") }}</label>
            <input id="default-profile" v-model="settings.default_access_profile" maxlength="64" />
          </div>
        </fieldset>
        <fieldset>
          <legend>{{ t("app.admin.wifi") }}</legend>
          <label class="check">
            <input v-model="settings.wifi_enabled" type="checkbox" name="wifi_enabled" />
            {{ t("app.admin.wifi_enabled") }}
          </label>
          <template v-if="settings.wifi_enabled && !creating">
            <div class="field">
              <label for="wifi-ssid">{{ t("app.admin.wifi_ssid") }}</label>
              <input id="wifi-ssid" v-model="wifiForm.ssid" maxlength="64" autocomplete="off" />
            </div>
            <div class="field">
              <label for="wifi-passphrase">{{ t("app.admin.wifi_passphrase") }}</label>
              <input
                id="wifi-passphrase"
                v-model="wifiForm.passphrase"
                type="password"
                maxlength="128"
                autocomplete="new-password"
                :placeholder="site?.wifi?.passphrase_set ? t('app.admin.wifi_passphrase_set') : ''"
              />
            </div>
            <p
              v-if="site?.wifi && !site.wifi.passphrase_today"
              role="alert"
              class="flash flash--alert"
              data-testid="wifi-stale"
            >
              {{ t("app.admin.wifi_stale") }}
            </p>
            <button
              type="button"
              class="button button--small"
              data-action="generate-passphrase"
              @click="generatePassphrase"
            >
              {{ t("app.admin.wifi_generate") }}
            </button>
            <p v-if="generatedPassphrase" class="flash flash--notice" data-testid="wifi-generated">
              {{ t("app.admin.wifi_generated") }} <code>{{ generatedPassphrase }}</code>
              <button
                type="button"
                class="button button--small"
                data-action="activate-passphrase"
                :disabled="wifiBusy"
                @click="activatePassphrase"
              >
                {{ t("app.admin.wifi_activate") }}
              </button>
            </p>
            <ActionFeedback :feedback="fb" at="wifi" />
            <p class="muted">{{ t("app.admin.wifi_limit") }}</p>
          </template>
        </fieldset>
        <fieldset>
          <legend>{{ t("app.admin.label_format") }}</legend>
          <div class="field">
            <label for="label-width">{{ t("app.admin.label_width") }}</label>
            <input
              id="label-width"
              v-model.number="settings.label_width_mm"
              type="number"
              min="25"
              max="110"
            />
          </div>
          <div class="field">
            <label for="label-height">{{ t("app.admin.label_height") }}</label>
            <input
              id="label-height"
              v-model.number="settings.label_height_mm"
              type="number"
              min="25"
              max="160"
            />
          </div>
        </fieldset>
        <label class="check">
          <input v-model="settings.expected_only" type="checkbox" name="expected_only" />
          {{ t("app.admin.expected_only") }}
        </label>
        <label class="check">
          <input v-model="settings.reminder_enabled" type="checkbox" name="reminder_enabled" />
          {{ t("app.admin.reminder_enabled") }}
        </label>
        <div v-if="settings.reminder_enabled" class="field">
          <label for="site-reminder-at">{{ t("app.admin.reminder_at") }}</label>
          <input id="site-reminder-at" v-model="settings.reminder_at" type="time" required />
        </div>
        <label class="check">
          <input v-model="settings.overstay_alert" type="checkbox" name="overstay_alert" />
          {{ t("app.admin.overstay_alert") }}
        </label>
        <div v-if="settings.overstay_alert" class="field">
          <label for="site-overstay-margin">{{ t("app.admin.overstay_margin_min") }}</label>
          <input
            id="site-overstay-margin"
            v-model.number="settings.overstay_margin_min"
            type="number"
            min="0"
            max="240"
          />
        </div>
        <div class="field">
          <label for="site-parcel-reminder">{{ t("app.admin.parcel_reminder_hours") }}</label>
          <input
            id="site-parcel-reminder"
            v-model.number="settings.parcel_reminder_hours"
            type="number"
            min="0"
            max="168"
          />
        </div>
        <div class="field">
          <label for="site-reception-email">{{ t("app.admin.reception_email") }}</label>
          <input
            id="site-reception-email"
            v-model.trim="settings.reception_email"
            type="email"
            name="reception_email"
            autocomplete="email"
            maxlength="254"
          />
        </div>
        <label class="check">
          <input v-model="settings.employee_presence" type="checkbox" name="employee_presence" />
          {{ t("app.admin.employee_presence") }}
        </label>
        <label v-if="site?.shared" class="check">
          <input v-model="settings.shared_registry" type="checkbox" name="shared_registry" />
          {{ t("app.admin.shared_registry") }}
        </label>
        <label v-if="site?.shared" class="check">
          <input
            v-model="settings.shared_watchlist"
            type="checkbox"
            name="shared_watchlist"
            :disabled="!canShareWatchlist"
            :aria-describedby="canShareWatchlist ? undefined : 'shared-watchlist-requires'"
          />
          {{ t("app.admin.shared_watchlist") }}
        </label>
        <p v-if="site?.shared && !canShareWatchlist" id="shared-watchlist-requires" class="muted">
          {{ t("app.admin.shared_watchlist_requires") }}
        </p>
        <fieldset>
          <legend>{{ t("app.admin.available_hosts") }}</legend>
          <label class="check">
            <input v-model="settings.hosts_mode" type="radio" value="all" name="hosts_mode" />
            {{ t("app.admin.hosts_all") }}
          </label>
          <label class="check">
            <input v-model="settings.hosts_mode" type="radio" value="list" name="hosts_mode" />
            {{ t("app.admin.hosts_list") }}
          </label>
          <HostPicker v-if="settings.hosts_mode === 'list'" v-model="settings.hosts" />
        </fieldset>
        <RichTranslationsField
          :model-value="settings.waiting_area"
          name="waiting_area"
          :error="fieldErrors.waiting_area"
          :label="t('app.admin.waiting_area')"
          :locales="locales"
          profile="short"
          context="site_text.waiting_area"
          @update:model-value="
            settings.waiting_area = $event;
            editText('waiting_area');
          "
        />
        <RichTranslationsField
          :model-value="settings.instructions"
          name="instructions"
          :error="fieldErrors.instructions"
          :label="t('app.admin.instructions')"
          :locales="locales"
          profile="short"
          context="site_text.instructions"
          @update:model-value="
            settings.instructions = $event;
            editText('instructions');
          "
        />
        <!-- Consigne de badge, au récapitulatif seulement si le visiteur reçoit un badge. -->
        <RichTranslationsField
          :model-value="settings.badge_instructions"
          name="badge_instructions"
          :error="fieldErrors.badge_instructions"
          :label="t('app.admin.badge_instructions')"
          :locales="locales"
          profile="short"
          context="site_text.badge_instructions"
          @update:model-value="
            settings.badge_instructions = $event;
            editText('badge_instructions');
          "
        />
      </fieldset>
      <fieldset data-testid="site-policies">
        <legend>{{ t("app.admin.site_policies") }}</legend>
        <label v-for="kind in ['internal', 'safety', 'privacy']" :key="kind" class="check">
          <input v-model="settings.policy_kinds" type="checkbox" :value="kind" />
          {{ t(`app.admin.policy_kinds.${kind}`) }}
        </label>
      </fieldset>
      <fieldset data-testid="theme">
        <legend>{{ t("app.admin.theme") }}</legend>
        <KioskThemePreview
          :tenant-name="tenantName"
          :primary="shownColor('primary')"
          :welcome="welcomePlain"
          :locales="locales"
          :logo-url="previewAsset('logo')"
          :background-url="previewAsset('background')"
          :site-name="building.name"
        />
        <!-- Principale seulement : l'accent n'a plus d'effet depuis ADR-0027 (étape 3) ; sa valeur stockée est renvoyée telle quelle. -->
        <div v-for="key in ['primary'] as const" :key="key" class="field">
          <label :for="`color-${key}`">{{ t(`app.admin.color_${key}`) }}</label>
          <!-- Sans couleur propre au site : la couleur qui s'applique (entité, sinon produit), recopiée sur le site
               seulement si l'administrateur la change (audit neutre du 26/11 : #000000 affiché). -->
          <input
            :id="`color-${key}`"
            :value="shownColor(key)"
            type="color"
            @input="settings[key] = ($event.target as HTMLInputElement).value"
          />
          <span
            v-if="!settings[key] && site?.theme.colors?.[key]"
            class="muted"
            :data-testid="`inherited-${key}`"
          >
            {{ t("app.admin.color_inherited") }}
          </span>
          <!-- Point 22 : une information sous le champ, jamais une bande rouge ; sous 4,5:1, une phrase qui dit quoi
               faire (le serveur refuse alors l'enregistrement). -->
          <span v-if="contrast(shownColor(key)) !== null" class="muted" :data-testid="`contrast-${key}`">
            {{
              (contrast(shownColor(key)) ?? 0) >= AA
                ? t(inkKey(shownColor(key)), contrastParams(shownColor(key)))
                : t("app.admin.kiosk_preview.too_low", contrastParams(shownColor(key)))
            }}
          </span>
        </div>
        <div v-for="kind in THEME_ASSETS" :key="kind" class="field">
          <label :for="`theme-${kind}`">{{ t(`app.admin.${kind}`) }}</label>
          <p v-if="site?.theme.assets[kind]" class="muted">
            <img :src="site.theme.assets[kind]" :alt="t(`app.admin.${kind}`)" class="theme-preview" />
            <label class="check"
              ><input v-model="removals[kind]" type="checkbox" /> {{ t("app.remove") }}</label
            >
          </p>
          <FileInput
            :id="`theme-${kind}`"
            :accept="kind === 'background' ? 'image/png,image/jpeg' : 'image/png,image/jpeg,image/svg+xml'"
            @change="pick(kind, $event)"
          />
          <p v-if="kind === 'logo_alt'" id="theme-logo_alt-hint" class="muted">
            {{ t("app.admin.logo_alt_hint") }}
          </p>
        </div>
        <RichTranslationsField
          :model-value="settings.welcome"
          name="welcome"
          :error="fieldErrors.welcome"
          :label="t('app.admin.welcome')"
          :locales="locales"
          profile="short"
          context="site_text.welcome"
          @update:model-value="
            settings.welcome = $event;
            editText('welcome');
          "
        />
        <RichTranslationsField
          :model-value="settings.farewell"
          name="farewell"
          :error="fieldErrors.farewell"
          :label="t('app.admin.farewell')"
          :locales="locales"
          profile="short"
          context="site_text.farewell"
          @update:model-value="
            settings.farewell = $event;
            editText('farewell');
          "
        />
      </fieldset>
      <button type="submit" class="button" :aria-disabled="saving ? 'true' : 'false'">
        {{ t("app.save") }}
      </button>
      <!-- Retour à côté du bouton (en haut d'un formulaire de plusieurs écrans, hors de vue). -->
      <p v-if="saved" role="status" class="flash flash--notice">{{ t("app.saved") }}</p>
      <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
      <p v-else-if="fieldSummary" class="flash flash--alert">
        <button type="button" class="link" data-testid="fields-to-fix" @click="goToRefused">
          {{ fieldSummary }}
        </button>
      </p>
    </form>
    <SiteSettingsCopy v-if="site && !creating" :site-id="props.id" />
  </section>
</template>
