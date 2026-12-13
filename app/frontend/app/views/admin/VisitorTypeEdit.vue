<script setup lang="ts">
import FileInput from "@/components/FileInput.vue";
import { SUPPORTED_LOCALES } from "@/lib/i18n";
import { computed, onMounted, reactive, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { RouterLink, useRouter } from "vue-router";
import { INTERNAL_KEY_PATTERN, internalKeyFrom } from "@/lib/internalKey";
import AdvancedKey from "@/app/components/AdvancedKey.vue";
import FocusPanel from "@/app/components/FocusPanel.vue";
import { api, ApiError, errorMessage } from "@/lib/api";
import TranslationsField from "@/app/components/TranslationsField.vue";
import RichTranslationsField from "@/app/components/rich_text/RichTranslationsField.vue";
import { isBlank, type RichDoc } from "@/lib/rich_text/schema";
import { LABEL_FIELDS, moveLabelField, toggleLabelField } from "@/app/label";
import type {
  DocumentRequest,
  FormFieldOption,
  FormFieldRow,
  SiteRow,
  TaskTemplate,
  Translations,
  VisitorTypeRow,
} from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
import ActionFeedback from "@/components/ActionFeedback.vue";
import { useActionFeedback } from "@/lib/action_feedback";
import { sessionBadgeMode } from "@/app/stores/session";
// Type de visiteur (ADM-04) : nom, parcours ordonné, envois ; champs du formulaire (ADM-05).
// Type de visiteur (ADM-04) : nom, envois ; champs du formulaire (ADM-05). Le parcours (ADM-04, ADM-14) se règle dans
// l'onglet « Parcours » du Studio de la tablette (V2-14, E6) : cette fiche y renvoie et n'envoie plus flow / flow_rules.
const props = defineProps<{ id: string }>();
const { t, locale } = useI18n();
const router = useRouter();
// V2-13 : profil d'accès (Exos) seulement en mode « Badge Exos » de l'entité.
const exosBadges = computed(() => sessionBadgeMode() === "exos");
// Modèle de parcours (ADM-15) : copie complète du type sous une nouvelle clé.
const duplicateDraft = reactive({ key: "", name: "" });
// Identifiant de la copie proposé d'après son nom, tant qu'il n'a pas été modifié.
let proposedDuplicateKey = "";
watch(
  () => duplicateDraft.name,
  (name) => {
    if (duplicateDraft.key && duplicateDraft.key !== proposedDuplicateKey) return;
    duplicateDraft.key = proposedDuplicateKey = internalKeyFrom(name);
  },
);
function duplicate() {
  return run("duplicate", async () => {
    const created = (
      await api<{ visitor_type: VisitorTypeRow }>(`${base.value}/duplicate`, {
        method: "POST",
        body: JSON.stringify({ key: duplicateDraft.key, name_i18n: { fr: duplicateDraft.name } }),
      })
    ).visitor_type;
    Object.assign(duplicateDraft, { key: "", name: "" });
    await router.push(`/admin/visitor_types/${created.public_id}`);
  });
}
// Modèle appliqué à ce type (ADM-15) : un autre type de l'entité, aperçu des différences, puis application.
const templates = ref<VisitorTypeRow[]>([]);
const templateId = ref("");
const templateChanges = ref<string[] | null>(null);
// Champs de même clé mais d'un autre type : nommés, et l'application n'est pas proposée (le serveur la refuse aussi).
const templateConflicts = ref<string[]>([]);
interface TemplateChanges {
  settings: string[];
  fields: { added: string[]; updated: string[] };
  kept_fields: string[];
  kind_conflicts: string[];
  safety_video: boolean;
  labels?: Record<string, string>;
  // Parcours (revue E6-M1, décision Axionyx 23h03 point 3) : appliquer le modèle remplace le brouillon du parcours en
  // cours d'édition dans le Studio. Forme servie par VisitorTypeTemplate.journey_changes (JourneyReplace).
  journey?: JourneyReplace | null;
}
// Remplacement du brouillon du parcours annoncé par le serveur : étapes du chemin courant avant et après.
interface JourneyReplace {
  replaces_draft: boolean;
  before: string[];
  after: string[];
}
const JOURNEY_REPLACE_CONFIRM = "confirm_journey_replace";
const JOURNEY_REPLACE_REFUSED = "journey_replace_unconfirmed"; // 409 éventuel si l'application n'était pas confirmée
const templateJourney = ref<JourneyReplace | null>(null);
const confirmingReplace = ref(false);
const stepsLine = (steps: string[]) => steps.map((step) => t(`app.journeys.steps.${step}`)).join(" › ");
function applyTemplate() {
  if (templateJourney.value?.replaces_draft) confirmingReplace.value = true;
  else void sendTemplate(true);
}
function confirmReplace() {
  confirmingReplace.value = false;
  void sendTemplate(true, true);
}
function resetTemplatePreview() {
  templateChanges.value = null;
  templateJourney.value = null;
  confirmingReplace.value = false;
  templateConflicts.value = [];
}
async function sendTemplate(apply: boolean, confirmJourney = false) {
  fb.clear();
  try {
    const body: Record<string, unknown> = { template: templateId.value, apply };
    if (confirmJourney) body[JOURNEY_REPLACE_CONFIRM] = true;
    const result = await api<{ changes: TemplateChanges; applied: boolean }>(`${base.value}/apply_template`, {
      method: "POST",
      body: JSON.stringify(body),
    });
    const c = result.changes;
    // Champs nommés par leur libellé (rendu par le serveur), la clé seulement à défaut (point 21, 27/11).
    const name = (key: string) => c.labels?.[key] ?? key;
    templateConflicts.value = c.kind_conflicts.map((key) =>
      t("app.admin.template_kind_conflict", { key: name(key) }),
    );
    // Parcours annoncé dès qu'il change, même si aucun travail en cours n'est remplacé.
    const journeyChanges = !!c.journey && c.journey.before.join() !== c.journey.after.join();
    templateChanges.value = [
      ...(journeyChanges ? [t("app.admin.template_setting.flow")] : []),
      ...c.settings.map((key) => t(`app.admin.template_setting.${key}`)),
      ...c.fields.added.map((key) => t("app.admin.template_field_added", { key: name(key) })),
      ...c.fields.updated.map((key) => t("app.admin.template_field_updated", { key: name(key) })),
      ...(c.safety_video ? [t("app.admin.template_setting.safety_video")] : []),
      ...(c.journey?.replaces_draft ? [t("app.admin.template_journey_replaced")] : []),
    ];
    templateJourney.value = c.journey?.replaces_draft ? c.journey : null;
    if (result.applied) {
      templateChanges.value = null;
      await load();
      fb.ok("template", t("app.saved")); // seulement après l'application, jamais pour un aperçu
    }
  } catch (e) {
    // Le serveur refuse une application non confirmée : la confirmation s'ouvre avec ce qu'il annonce.
    const refused =
      e instanceof ApiError && e.status === 409
        ? (e.payload as { error?: string; journey?: JourneyReplace })
        : null;
    if (refused?.error === JOURNEY_REPLACE_REFUSED && refused.journey) {
      templateJourney.value = { ...refused.journey, replaces_draft: true };
      confirmingReplace.value = true;
      return;
    }
    fb.fail("template", e, t("common.not_found"));
  }
}
const locales = SUPPORTED_LOCALES; // langues = fichiers présents (KIO-02, lib/i18n.ts)
const type = ref<VisitorTypeRow | null>(null);
// Retour de chaque action à côté de son bouton (« Modifications enregistrées » tombait en haut
// d'une page de plusieurs écrans).
const fb = useActionFeedback();
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const form = reactive({
  name_i18n: {} as Translations,
  send_wifi: true,
  send_policy: true,
  // Documentation de sécurité jointe à l'invitation (VIS-04) : réglable ici, plus seulement par un modèle.
  send_safety_docs: false,
  group_visit: false,
  access_profile: "",
  print_label: false,
  // Modèle d'étiquette (REC-10) : champs imprimés et leur ordre ; le QR de sortie est toujours imprimé.
  label_fields: [] as string[],
  announce_default: false,
  // Approbation par un responsable avant l'invitation (VIS-16).
  requires_approval: false,
  // Liste de tâches de l'intervenant (VIS-11), présentée par l'écran « tasks » du parcours.
  task_templates: [] as TaskTemplate[],
  // Consignes de sécurité (KIO-12) : document de l'éditeur riche par langue (V2 point 15 ; le serveur en tire le texte
  // brut), à chaque visite ou à la première seulement.
  safety_doc: {} as Record<string, RichDoc | null>,
  safety_frequency: "every" as "every" | "first",
  // Questionnaire de pré-visite et documents à déposer (VIS-13).
  questionnaire: false,
  document_requests: [] as DocumentRequest[],
});
function addDocument() {
  form.document_requests = [...form.document_requests, { key: "", label_i18n: {}, required: true }];
}
function removeDocument(index: number) {
  form.document_requests = form.document_requests.filter((_, i) => i !== index);
}
// Vidéo courte des consignes (KIO-12) : envoyée à part (MP4, 30 Mo au plus).
// Écran « Consignes » absent du parcours PUBLIÉ de ce type (V2 point 15, geste tôt du 08/12, décision d'Axionyx 06h05) :
// les consignes saisies ici ne seraient montrées à personne.
// Seulement si quelque chose serait montré (revue sf-m1 du 08/12, tranché par Axionyx 06h32) : une consigne saisie dans
// une langue (même pas encore enregistrée), une vidéo enregistrée ou choisie.
const safetyContent = computed(
  () =>
    Object.values(form.safety_doc).some((doc) => !isBlank(doc)) ||
    !!type.value?.safety_video ||
    !!safetyVideo.value,
);
const safetyStepMissing = computed(
  () => !!type.value && safetyContent.value && !(type.value.journey_summary ?? []).includes("safety"),
);
const safetyVideo = ref<File | null>(null);
// Champ vidé après l'envoi (regeste de b9a5938b) : sinon rechoisir le même fichier n'émet aucun « change ».
const videoInput = ref<{ clear: () => void } | null>(null);
function pickVideo(event: Event) {
  safetyVideo.value = (event.target as HTMLInputElement).files?.[0] ?? null;
}
// Envoyer ou retirer la vidéo ne recharge jamais le formulaire : seule la vidéo change, la saisie en cours reste
// (geste réel du lot 3, 02/12 : un texte non enregistré était perdu au clic « Envoyer la vidéo »).
function takeVideo(row: VisitorTypeRow) {
  if (type.value) type.value = { ...type.value, safety_video: row.safety_video };
}
// Revue ap-m4 (revue de code ba07fed1) : seul un ENVOI refusé marque le champ ; l'échec d'un retrait est dit, champ intact.
const videoAction = ref<"upload" | "remove" | null>(null);
function uploadVideo() {
  videoAction.value = "upload";
  return run("video", async () => {
    if (!safetyVideo.value) return;
    const body = new FormData();
    body.append("video", safetyVideo.value);
    takeVideo(
      (await api<{ visitor_type: VisitorTypeRow }>(`${base.value}/safety_video`, { method: "POST", body }))
        .visitor_type,
    );
    safetyVideo.value = null;
    videoInput.value?.clear();
  });
}
// Refus du serveur (422 fields.video) : son texte à côté du champ, champ marqué (démo 272f0f55, relecture2 17h53).
const videoRefused = computed(
  () => videoAction.value === "upload" && fb.state.key === "video" && fb.state.kind === "error",
);
function removeVideo() {
  videoAction.value = "remove";
  return run("video", async () => {
    takeVideo(
      (await api<{ visitor_type: VisitorTypeRow }>(`${base.value}/safety_video`, { method: "DELETE" }))
        .visitor_type,
    );
  });
}
function addTask() {
  form.task_templates = [...form.task_templates, { label_i18n: {}, kind: "checklist", required: true }];
}
function removeTask(index: number) {
  form.task_templates = form.task_templates.filter((_, i) => i !== index);
}
const fields = ref<FormFieldRow[]>([]);
// Libellé et valeurs d'une liste saisis dans chaque langue (audit neutre du 26/11 : français seulement, la borne
// restait en français en DE/EN) ; le français est exigé, les autres langues retombent sur lui.
const draft = reactive({
  key: "",
  kind: "text" as FormFieldRow["kind"],
  label_i18n: {} as Translations,
  requirement: "optional" as FormFieldRow["requirement"],
  options: "",
  options_i18n: {} as Translations,
});
// Identifiants proposés d'après le libellé français tant qu'ils n'ont pas été modifiés à la main (point 21, 27/11) :
// nouveau champ et documents demandés.
let proposedFieldKey = "";
watch(
  () => draft.label_i18n.fr,
  (label) => {
    if (draft.key && draft.key !== proposedFieldKey) return;
    draft.key = proposedFieldKey = internalKeyFrom(label ?? "");
  },
);
const proposedDocKeys = new WeakMap<object, string>();
watch(
  () => form.document_requests.map((request) => request.label_i18n.fr),
  () => {
    for (const request of form.document_requests) {
      if (request.key && request.key !== proposedDocKeys.get(request)) continue;
      request.key = internalKeyFrom(request.label_i18n.fr ?? "");
      proposedDocKeys.set(request, request.key);
    }
  },
);
function optionLabels(text: string | undefined) {
  return (text ?? "")
    .split(",")
    .map((label) => label.trim())
    .filter(Boolean);
}
function draftOptions() {
  const byLocale = Object.fromEntries(
    locales.map((l) => [l, optionLabels(l === "fr" ? draft.options : draft.options_i18n[l])]),
  );
  return byLocale.fr.map((label, i) => ({
    value: `option_${i + 1}`,
    label_i18n: Object.fromEntries(
      locales.map((l) => [l, l === "fr" ? label : byLocale[l][i]]).filter(([, v]) => v),
    ),
  }));
}
const sites = ref<SiteRow[]>([]);
const previewSite = ref("");
// Aperçu du parcours au kiosque (ADM-08) : jeton signé de 10 minutes, ouvert dans un nouvel onglet.
async function openPreview() {
  fb.clear();
  try {
    const { url } = await api<{ url: string }>("/app/admin/previews", {
      method: "POST",
      body: JSON.stringify({ site: previewSite.value, visitor_type: props.id }),
    });
    window.open(url, "_blank", "noopener");
    fb.ok("preview", t("app.feedback.preview_opened"));
  } catch (e) {
    fb.fail("preview", e, t("common.not_found"));
  }
}
// Aperçu PDF du modèle en cours d'édition (visiteur fictif), avant même l'enregistrement.
const labelPreviewUrl = computed(() => {
  const q = new URLSearchParams();
  form.label_fields.forEach((field) => q.append("fields[]", field));
  return `/app/admin/visitor_types/${props.id}/label_preview.pdf?${q.toString()}`;
});
const base = computed(() => `/app/admin/visitor_types/${props.id}`);
function fill(row: VisitorTypeRow) {
  type.value = row;
  Object.assign(form, {
    name_i18n: { ...row.name_i18n },
    send_wifi: row.send_wifi,
    send_policy: row.send_policy,
    send_safety_docs: row.send_safety_docs ?? false,
    group_visit: row.group_visit,
    access_profile: row.access_profile ?? "",
    print_label: row.print_label,
    label_fields: [...(row.label_fields ?? [])],
    announce_default: row.announce_default,
    requires_approval: row.requires_approval ?? false,
    task_templates: (row.task_templates ?? []).map((task) => ({
      ...task,
      label_i18n: { ...task.label_i18n },
    })),
    safety_doc: { ...(row.safety_doc ?? {}) },
    safety_frequency: row.safety_frequency ?? "every",
    questionnaire: row.questionnaire ?? false,
    document_requests: (row.document_requests ?? []).map((r) => ({ ...r, label_i18n: { ...r.label_i18n } })),
  });
  fields.value = row.form_fields ?? [];
}
async function run(key: string, action: () => Promise<void>, success = t("app.saved")) {
  fb.clear();
  try {
    await action();
    fb.ok(key, success);
  } catch (e) {
    fb.fail(key, e, t("common.not_found"));
  }
}
// VIS-16 : personne qui détient « Approuver les visites » n'a d'adresse e-mail.
const approversReachable = ref<boolean | null>(null);
function save() {
  return run("save", async () => {
    fill(
      (
        await api<{ visitor_type: VisitorTypeRow; approvers_reachable?: boolean }>(base.value, {
          method: "PATCH",
          body: JSON.stringify({ visitor_type: form }),
        }).then((result) => {
          approversReachable.value = result.approvers_reachable ?? null;
          return result;
        })
      ).visitor_type,
    );
  });
}
function updateField(field: FormFieldRow) {
  return run(`field:${field.key}`, async () => {
    await api(`${base.value}/form_fields/${field.key}`, {
      method: "PATCH",
      body: JSON.stringify({
        form_field: {
          requirement: field.requirement,
          label_i18n: field.label_i18n,
          position: field.position,
        },
      }),
    });
  });
}
// Libellé d'un champ existant : FR/DE/EN, et pour une liste le libellé de chaque valeur, dans
// le même ordre ; la clé et les valeurs enregistrées ne changent jamais (les réponses déjà saisies restent lisibles).
const labelEdit = ref<{
  field: FormFieldRow;
  label_i18n: Translations;
  options: Record<string, string>;
} | null>(null);
const labelEditError = ref<string | null>(null);
function openLabelEdit(field: FormFieldRow) {
  labelEditError.value = null;
  labelEdit.value = {
    field,
    label_i18n: { ...field.label_i18n },
    options: Object.fromEntries(
      locales.map((l) => [l, field.options.map((o) => o.label_i18n[l] ?? "").join(", ")]),
    ),
  };
}
function saveLabelEdit() {
  const edit = labelEdit.value;
  if (!edit) return;
  const field = edit.field;
  let options: FormFieldOption[] | undefined;
  if (field.kind === "list") {
    const byLocale = Object.fromEntries(locales.map((l) => [l, optionLabels(edit.options[l])]));
    const wrong = locales.filter((l) => byLocale[l].length && byLocale[l].length !== field.options.length);
    if (byLocale.fr.length !== field.options.length || wrong.length) {
      labelEditError.value = t("app.admin.field_label_edit.options_count", { count: field.options.length });
      return;
    }
    options = field.options.map((option, i) => ({
      value: option.value,
      label_i18n: Object.fromEntries(locales.map((l) => [l, byLocale[l][i]]).filter(([, v]) => v)),
    }));
  }
  const label_i18n = Object.fromEntries(
    Object.entries(edit.label_i18n)
      .map(([l, v]) => [l, (v ?? "").trim()])
      .filter(([, v]) => v),
  );
  // Succès sur la ligne du champ, panneau refermé ; échec dans le panneau, resté ouvert.
  return (async () => {
    fb.clear();
    labelEditError.value = null;
    try {
      const result = await api<{ form_field: FormFieldRow }>(`${base.value}/form_fields/${field.key}`, {
        method: "PATCH",
        body: JSON.stringify({ form_field: { label_i18n, ...(options ? { options } : {}) } }),
      });
      Object.assign(field, result.form_field);
      labelEdit.value = null;
      fb.ok(`field:${field.key}`, t("app.saved"));
    } catch (e) {
      labelEditError.value = errorMessage(e, t("common.error"), t("app.forbidden"), t("common.not_found"));
    }
  })();
}
function removeField(field: FormFieldRow) {
  return run("fields", async () => {
    await api(`${base.value}/form_fields/${field.key}`, { method: "DELETE" });
    fields.value = fields.value.filter((f) => f.key !== field.key);
  });
}
function addField() {
  return run("add-field", async () => {
    const options = draft.kind === "list" ? draftOptions() : undefined;
    const created = (
      await api<{ form_field: FormFieldRow }>(`${base.value}/form_fields`, {
        method: "POST",
        body: JSON.stringify({
          form_field: {
            key: draft.key,
            kind: draft.kind,
            requirement: draft.requirement,
            position: fields.value.length,
            label_i18n: Object.fromEntries(Object.entries(draft.label_i18n).filter(([, v]) => v?.trim())),
            options,
          },
        }),
      })
    ).form_field;
    fields.value = [...fields.value, created];
    Object.assign(draft, {
      key: "",
      label_i18n: {},
      options: "",
      options_i18n: {},
      kind: "text",
      requirement: "optional",
    });
  });
}
// Rechargé quand l'adresse change d'identifiant (ouverture du type dupliqué, ADM-15).
watch(
  () => props.id,
  () => void load(),
);
onMounted(() => load());
async function load() {
  try {
    const result = await api<{
      visitor_type: VisitorTypeRow;
      approvers_reachable?: boolean;
    }>(base.value);
    approversReachable.value = result.approvers_reachable ?? null;
    fill(result.visitor_type);
    sites.value = (await api<{ sites: SiteRow[] }>("/app/admin/sites")).sites;
    previewSite.value = (sites.value.find((s) => s.default_site) ?? sites.value[0])?.public_id ?? "";
    templates.value = (
      await api<{ visitor_types: VisitorTypeRow[] }>("/app/admin/visitor_types")
    ).visitor_types.filter((row) => row.public_id !== props.id);
    templateId.value = templates.value[0]?.public_id ?? "";
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
</script>
<template>
  <section class="panel" data-testid="visitor-type-edit">
    <h1>{{ type?.name }}</h1>
    <LoadFailed v-if="loadError" :error="loadError" not-found @retry="load" />
    <form v-if="type" class="form" @submit.prevent="save">
      <TranslationsField
        v-model="form.name_i18n"
        name="type_name"
        :label="t('app.admin.type_name')"
        :locales="locales"
      />
      <!-- Parcours (V2-14, E6) : réglé dans l'onglet « Parcours » du Studio de la tablette, plus sur cette fiche. -->
      <fieldset data-testid="journey-studio-link">
        <legend>{{ t("app.admin.flow") }}</legend>
        <p class="muted">{{ t("app.journeys.moved_intro") }}</p>
        <RouterLink :to="`/admin/studio?tab=journeys&type=${encodeURIComponent(props.id)}`">
          {{ t("app.journeys.moved_link") }}
        </RouterLink>
      </fieldset>
      <fieldset data-testid="safety">
        <legend>{{ t("app.admin.safety") }}</legend>
        <p class="muted">{{ t("app.admin.safety_intro") }}</p>
        <!-- Parcours PUBLIÉ sans l'écran Consignes (journey_summary, même source que la tablette) : le texte ne sera pas
             montré ; on le dit, sans ajouter l'étape. -->
        <p v-if="safetyStepMissing" class="notice-info" data-testid="safety-step-missing">
          {{ t("app.admin.safety_step_missing") }}
          <RouterLink :to="`/admin/studio?tab=journeys&type=${encodeURIComponent(props.id)}`">
            {{ t("app.admin.safety_step_link") }}
          </RouterLink>
        </p>
        <RichTranslationsField
          :model-value="form.safety_doc"
          name="safety_text"
          :label="t('app.admin.safety_text')"
          :locales="locales"
          profile="long"
          context="safety"
          @update:model-value="form.safety_doc = $event"
        />
        <div class="field">
          <label for="safety-frequency">{{ t("app.admin.safety_frequency") }}</label>
          <select id="safety-frequency" v-model="form.safety_frequency">
            <option value="every">{{ t("app.admin.safety_frequencies.every") }}</option>
            <option value="first">{{ t("app.admin.safety_frequencies.first") }}</option>
          </select>
        </div>
        <p v-if="type?.safety_video" class="muted" data-testid="safety-video-present">
          {{ t("app.admin.safety_video_present", { size: Math.ceil(type.safety_video.size / 1048576) }) }}
          <button type="button" class="link" @click="removeVideo">{{ t("app.remove") }}</button>
        </p>
        <div class="field">
          <label for="safety-video">{{ t("app.admin.safety_video") }}</label>
          <FileInput
            id="safety-video"
            ref="videoInput"
            accept="video/mp4"
            :aria-invalid="videoRefused ? 'true' : undefined"
            :described-by="videoRefused ? 'safety-video-error' : undefined"
            @change="pickVideo"
          />
        </div>
        <button v-if="safetyVideo" type="button" class="button button--small" @click="uploadVideo">
          {{ t("app.admin.safety_video_upload") }}
        </button>
        <ActionFeedback :feedback="fb" at="video" error-id="safety-video-error" />
      </fieldset>
      <fieldset data-testid="pre-visit">
        <legend>{{ t("app.admin.pre_visit") }}</legend>
        <p class="muted">{{ t("app.admin.pre_visit_intro") }}</p>
        <label class="check">
          <input v-model="form.questionnaire" type="checkbox" name="questionnaire" />
          {{ t("app.admin.questionnaire") }}
        </label>
        <div v-for="(request, index) in form.document_requests" :key="index" class="panel">
          <TranslationsField
            v-model="request.label_i18n"
            :name="`doc_${index}`"
            :label="t('app.admin.document_label', { n: index + 1 })"
            :locales="locales"
          />
          <AdvancedKey
            :id="`doc-key-${index}`"
            v-model="request.key"
            :label="t('app.admin.type_key')"
            :pattern="INTERNAL_KEY_PATTERN"
            required
          />
          <label class="check">
            <input v-model="request.required" type="checkbox" :name="`doc_required_${index}`" />
            {{ t("app.admin.document_required") }}
          </label>
          <button type="button" class="link" @click="removeDocument(index)">{{ t("app.remove") }}</button>
        </div>
        <button
          v-if="form.document_requests.length < 10"
          type="button"
          class="button button--small"
          @click="addDocument"
        >
          {{ t("app.admin.document_add") }}
        </button>
      </fieldset>
      <fieldset data-testid="label-template">
        <legend>{{ t("app.admin.label_template") }}</legend>
        <p class="muted small">{{ t("app.admin.label_template_intro") }}</p>
        <ol class="flow" data-testid="label-fields">
          <li v-for="(field, index) in form.label_fields" :key="field">
            {{ t(`app.admin.label_fields.${field}`) }}
            <button
              type="button"
              class="link"
              :aria-label="t('app.admin.move_up')"
              :disabled="index === 0"
              @click="form.label_fields = moveLabelField(form.label_fields, index, -1)"
            >
              ↑
            </button>
            <button
              type="button"
              class="link"
              :aria-label="t('app.admin.move_down')"
              :disabled="index === form.label_fields.length - 1"
              @click="form.label_fields = moveLabelField(form.label_fields, index, 1)"
            >
              ↓
            </button>
          </li>
        </ol>
        <label v-for="field in LABEL_FIELDS" :key="field" class="check">
          <input
            type="checkbox"
            :checked="form.label_fields.includes(field)"
            @change="form.label_fields = toggleLabelField(form.label_fields, field)"
          />
          {{ t(`app.admin.label_fields.${field}`) }}
        </label>
        <p
          v-if="form.label_fields.includes('logo') && type?.label_logo_unprinted?.length"
          class="flash flash--alert"
          role="status"
          data-testid="label-logo-unprinted"
        >
          {{ t("app.admin.label_logo_unprinted", { sites: type.label_logo_unprinted.join(", ") }) }}
        </p>
        <a
          class="button button--small"
          :href="labelPreviewUrl"
          target="_blank"
          rel="noopener"
          data-action="label-preview"
          >{{ t("app.admin.label_preview") }}</a
        >
      </fieldset>
      <fieldset data-testid="task-templates">
        <legend>{{ t("app.admin.tasks") }}</legend>
        <p class="muted">{{ t("app.admin.tasks_intro") }}</p>
        <div v-for="(task, index) in form.task_templates" :key="index" class="panel">
          <TranslationsField
            v-model="task.label_i18n"
            :name="`task_${index}`"
            :label="t('app.admin.task_label', { n: index + 1 })"
            :locales="locales"
          />
          <label>
            {{ t("app.admin.task_kind") }}
            <select v-model="task.kind" :name="`task_kind_${index}`">
              <option value="checklist">{{ t("app.admin.task_kinds.checklist") }}</option>
              <option value="ppe">{{ t("app.admin.task_kinds.ppe") }}</option>
            </select>
          </label>
          <label class="check">
            <input v-model="task.required" type="checkbox" :name="`task_required_${index}`" />
            {{ t("app.admin.task_required") }}
          </label>
          <button type="button" class="link" @click="removeTask(index)">{{ t("app.remove") }}</button>
        </div>
        <button
          v-if="form.task_templates.length < 20"
          type="button"
          class="button button--small"
          @click="addTask"
        >
          {{ t("app.admin.task_add") }}
        </button>
      </fieldset>
      <fieldset>
        <legend>{{ t("app.admin.sending") }}</legend>
        <label class="check"
          ><input v-model="form.send_wifi" type="checkbox" /> {{ t("app.admin.send_wifi") }}</label
        >
        <label class="check"
          ><input v-model="form.send_policy" type="checkbox" /> {{ t("app.admin.send_policy") }}</label
        >
        <label class="check"
          ><input v-model="form.send_safety_docs" type="checkbox" />
          {{ t("app.admin.send_safety_docs") }}</label
        >
        <label class="check"
          ><input v-model="form.group_visit" type="checkbox" /> {{ t("app.admin.group_visit") }}</label
        >
        <label class="check"
          ><input v-model="form.requires_approval" type="checkbox" name="requires_approval" />
          {{ t("app.admin.requires_approval") }}</label
        >
        <p
          v-if="form.requires_approval && approversReachable === false"
          class="flash flash--warning"
          role="status"
          data-testid="approvers-unreachable"
        >
          {{ t("app.admin.approvers_unreachable") }}
        </p>
        <label class="check"
          ><input v-model="form.print_label" type="checkbox" name="print_label" />
          {{ t("app.admin.print_label") }}</label
        >
        <div v-if="exosBadges" class="field">
          <label for="type-access-profile">{{ t("app.admin.type_access_profile") }}</label>
          <input id="type-access-profile" v-model="form.access_profile" maxlength="64" />
        </div>
      </fieldset>
      <button type="submit" class="button">{{ t("app.save") }}</button>
      <ActionFeedback :feedback="fb" at="save" />
    </form>

    <form v-if="sites.length" class="form form--inline" data-testid="preview" @submit.prevent="openPreview">
      <div class="field">
        <label for="preview-site">{{ t("app.admin.preview_site") }}</label>
        <select id="preview-site" v-model="previewSite">
          <option v-for="site in sites" :key="site.public_id" :value="site.public_id">{{ site.name }}</option>
        </select>
      </div>
      <button type="submit" class="button button--small">{{ t("app.admin.open_preview") }}</button>
      <ActionFeedback :feedback="fb" at="preview" />
    </form>

    <form class="form form--inline" data-testid="duplicate" @submit.prevent="duplicate">
      <fieldset>
        <legend>{{ t("app.admin.duplicate") }}</legend>
        <p class="muted">{{ t("app.admin.duplicate_intro") }}</p>
        <div class="field">
          <label for="duplicate-name">{{ t("app.admin.duplicate_name") }}</label>
          <input id="duplicate-name" v-model="duplicateDraft.name" required maxlength="120" />
        </div>
        <AdvancedKey
          id="duplicate-key"
          v-model="duplicateDraft.key"
          :label="t('app.admin.duplicate_key')"
          :pattern="INTERNAL_KEY_PATTERN"
          required
        />
        <button type="submit" class="button button--small">{{ t("app.admin.duplicate_submit") }}</button>
        <ActionFeedback :feedback="fb" at="duplicate" />
      </fieldset>
    </form>

    <form
      v-if="templates.length"
      class="form form--inline"
      data-testid="apply-template"
      @submit.prevent="sendTemplate(false)"
    >
      <fieldset>
        <legend>{{ t("app.admin.template_apply") }}</legend>
        <p class="muted">{{ t("app.admin.template_intro") }}</p>
        <div class="field">
          <label for="template-source">{{ t("app.admin.template_source") }}</label>
          <select id="template-source" v-model="templateId" @change="resetTemplatePreview">
            <option v-for="row in templates" :key="row.public_id" :value="row.public_id">
              {{ row.name }}
            </option>
          </select>
        </div>
        <button type="submit" class="button button--small">{{ t("app.admin.copy.show") }}</button>
        <template v-if="templateChanges">
          <p v-if="templateChanges.length === 0" class="muted">{{ t("app.admin.template_nothing") }}</p>
          <template v-else>
            <p>{{ t("app.admin.template_preview") }}</p>
            <ul data-testid="template-changes">
              <li v-for="line in templateChanges" :key="line">{{ line }}</li>
            </ul>
            <ul v-if="templateConflicts.length" class="error" role="alert" data-testid="template-conflicts">
              <li v-for="line in templateConflicts" :key="line">{{ line }}</li>
            </ul>
            <button
              v-else
              type="button"
              class="button button--small"
              data-testid="template-apply"
              @click="applyTemplate"
            >
              {{ t("app.admin.template_submit") }}
            </button>
            <FocusPanel
              v-if="confirmingReplace && templateJourney"
              :title="t('app.admin.template_journey_title')"
              testid="journey-replace-confirm"
              @cancel="confirmingReplace = false"
            >
              <p>{{ t("app.admin.template_journey_intro") }}</p>
              <p>
                <strong>{{ t("app.admin.template_journey_before") }}</strong>
                <span data-testid="journey-replace-before">{{ stepsLine(templateJourney.before) }}</span>
              </p>
              <p>
                <strong>{{ t("app.admin.template_journey_after") }}</strong>
                <span data-testid="journey-replace-after">{{ stepsLine(templateJourney.after) }}</span>
              </p>
              <div class="actions-row">
                <button
                  type="button"
                  class="button button--small button--ghost"
                  data-testid="journey-replace-cancel"
                  @click="confirmingReplace = false"
                >
                  {{ t("app.admin.template_journey_cancel") }}
                </button>
                <button
                  type="button"
                  class="button button--small button--danger"
                  data-testid="journey-replace-ok"
                  @click="confirmReplace"
                >
                  {{ t("app.admin.template_journey_ok") }}
                </button>
              </div>
            </FocusPanel>
          </template>
        </template>
        <ActionFeedback :feedback="fb" at="template" />
      </fieldset>
    </form>

    <h3>{{ t("app.admin.fields") }}</h3>
    <p class="muted small" data-testid="fields-live">{{ t("app.admin.fields_live") }}</p>
    <ActionFeedback :feedback="fb" at="fields" />
    <table class="table" data-testid="form-fields">
      <thead>
        <tr>
          <th>{{ t("app.admin.field_label") }}</th>
          <th>{{ t("app.admin.field_kind") }}</th>
          <th>{{ t("app.admin.requirement") }}</th>
          <th></th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="field in fields" :key="field.key" :data-field="field.key">
          <td>{{ field.label_i18n[locale] || field.label_i18n.fr }}</td>
          <td>{{ t(`app.admin.kinds.${field.kind}`) }}</td>
          <td>
            <select
              v-model="field.requirement"
              :aria-label="t('app.admin.requirement')"
              @change="updateField(field)"
            >
              <option
                v-for="req in ['required', 'optional', 'hidden']"
                :key="req"
                :value="req"
                :disabled="field.key === 'last_name' && req !== 'required'"
              >
                {{ t(`app.admin.requirements.${req}`) }}
              </option>
            </select>
            <ActionFeedback :feedback="fb" :at="`field:${field.key}`" />
          </td>
          <td>
            <button type="button" class="link" @click="openLabelEdit(field)">
              {{ t("app.admin.field_label_edit.open") }}
            </button>
            <button v-if="!field.standard" type="button" class="link" @click="removeField(field)">
              {{ t("app.remove") }}
            </button>
          </td>
        </tr>
      </tbody>
    </table>
    <FocusPanel
      v-if="labelEdit"
      :title="t('app.admin.field_label_edit.title', { label: labelEdit.field.label_i18n.fr })"
      testid="field-label-edit"
      @cancel="labelEdit = null"
    >
      <form class="form" @submit.prevent="saveLabelEdit">
        <p class="muted small">{{ t("app.admin.field_label_edit.intro") }}</p>
        <div v-for="l in locales" :key="l" class="field">
          <label :for="`edit-field-label-${l}`"
            >{{ t("app.admin.field_label") }} ({{ l.toUpperCase() }})</label
          >
          <input
            :id="`edit-field-label-${l}`"
            v-model="labelEdit.label_i18n[l]"
            :lang="l"
            :required="l === 'fr'"
            maxlength="120"
          />
        </div>
        <template v-if="labelEdit.field.kind === 'list'">
          <div v-for="l in locales" :key="`o-${l}`" class="field">
            <label :for="`edit-field-options-${l}`"
              >{{ t("app.admin.field_options") }} ({{ l.toUpperCase() }})</label
            >
            <input :id="`edit-field-options-${l}`" v-model="labelEdit.options[l]" :lang="l" />
          </div>
        </template>
        <p v-if="labelEditError" role="alert" class="flash flash--alert">{{ labelEditError }}</p>
        <div class="actions">
          <button type="submit" class="button button--small">
            {{ t("app.admin.field_label_edit.save") }}
          </button>
          <button type="button" class="link" @click="labelEdit = null">
            {{ t("app.admin.field_label_edit.cancel") }}
          </button>
        </div>
      </form>
    </FocusPanel>
    <form class="form" data-testid="new-field" @submit.prevent="addField">
      <fieldset>
        <legend>{{ t("app.admin.new_field") }}</legend>
        <div v-for="l in locales" :key="l" class="field">
          <label :for="`field-label-${l}`">{{ t("app.admin.field_label") }} ({{ l.toUpperCase() }})</label>
          <input
            :id="`field-label-${l}`"
            v-model="draft.label_i18n[l]"
            :lang="l"
            :required="l === 'fr'"
            maxlength="120"
          />
        </div>
        <AdvancedKey
          id="field-key"
          v-model="draft.key"
          :label="t('app.admin.type_key')"
          :pattern="INTERNAL_KEY_PATTERN"
          required
        />
        <div class="field">
          <label for="field-kind">{{ t("app.admin.field_kind") }}</label>
          <select id="field-kind" v-model="draft.kind">
            <option v-for="kind in ['text', 'list', 'boolean', 'date']" :key="kind" :value="kind">
              {{ t(`app.admin.kinds.${kind}`) }}
            </option>
          </select>
        </div>
        <div v-if="draft.kind === 'list'" class="field">
          <label for="field-options">{{ t("app.admin.field_options") }}</label>
          <input id="field-options" v-model="draft.options" lang="fr" required />
        </div>
        <template v-if="draft.kind === 'list'">
          <div v-for="l in locales.filter((x) => x !== 'fr')" :key="l" class="field">
            <label :for="`field-options-${l}`"
              >{{ t("app.admin.field_options") }} ({{ l.toUpperCase() }})</label
            >
            <input :id="`field-options-${l}`" v-model="draft.options_i18n[l]" :lang="l" />
          </div>
        </template>
        <div class="field">
          <label for="field-requirement">{{ t("app.admin.requirement") }}</label>
          <select id="field-requirement" v-model="draft.requirement">
            <option v-for="req in ['required', 'optional', 'hidden']" :key="req" :value="req">
              {{ t(`app.admin.requirements.${req}`) }}
            </option>
          </select>
        </div>
        <button type="submit" class="button button--small">{{ t("app.admin.add_field") }}</button>
        <ActionFeedback :feedback="fb" at="add-field" />
      </fieldset>
    </form>
  </section>
</template>
