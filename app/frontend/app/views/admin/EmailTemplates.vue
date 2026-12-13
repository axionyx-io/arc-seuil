<script setup lang="ts">
import { stickyTopInset } from "@/lib/scroll_below_sticky";
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref, watch } from "vue";
import { onBeforeRouteLeave } from "vue-router";
import { useI18n } from "vue-i18n";
import { ApiError, api, errorMessage } from "@/lib/api";
import { goToRefusedField } from "@/lib/rich_text/go_to_refused";
import type { EmailTemplateItem, EmailTemplatesState } from "@/app/types";
import type { RichDoc } from "@/lib/rich_text/schema";
import LoadFailed from "@/components/LoadFailed.vue";
import RichTextEditor from "@/app/components/rich_text/RichTextEditor.vue";
import SubjectField from "@/app/components/rich_text/SubjectField.vue";
// E-mails de l'entité (ADM-13, V2 point 15, G10) : les 22 e-mails envoyés par Arc Seuil, rangés par destinataire ; par
// langue, l'objet (données propres à l'e-mail) et le corps entier dans l'éditeur type Word, avec les blocs obligatoires
// de l'e-mail (QR, détails, fait signalé…). Enregistrer vaut pour les prochains envois, après confirmation : un e-mail
// ne passe pas par la tablette ni par sa publication. Aperçu rendu par le serveur ; retour à l'e-mail par défaut.
const { t } = useI18n();
const state = ref<EmailTemplatesState | null>(null);
const error = ref<string | null>(null);
// Corps refusé par le serveur (422 fields « body ») : message au-dessus de l'éditeur, éditeur marqué, focus et curseur au
// début, amené sous ce qui est collé en haut, comme la fiche du site (regeste ba07fed1, relecture2 18:17Z).
const bodyError = ref<string | null>(null);
// Objet refusé (lot après livraison 09/12) : sa phrase au-dessus du champ, champ marqué et amené, comme le corps ;
// revue eb-m1 : chaque phrase à SON champ, les autres en bas.
const subjectError = ref<string | null>(null);
type EmailFieldRefusal = { field?: string; code?: string; message?: string };
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const notice = ref<string | null>(null);
const preview = ref<{ subject: string | null; default_subject?: string | null; body: string | null } | null>(
  null,
);
// Objet par défaut RÉEL de chaque e-mail et langue (geste réel du 02/12, E-M2), rendu par le mailer sur l'exemple.
const defaultSubjects = reactive(new Map<string, string | null>());
async function loadDefaultSubject(template: string, locale: string) {
  const key = `${template}|${locale}`;
  if (defaultSubjects.has(key)) return;
  try {
    const res = await api<{ default_subject: string | null }>("/app/admin/email_templates/preview", {
      method: "POST",
      body: JSON.stringify({ email_template: { template, locale } }),
    });
    defaultSubjects.set(key, res.default_subject ?? null);
  } catch {
    defaultSubjects.set(key, null);
  }
}
const defaultSubject = computed(() => defaultSubjects.get(`${choice.template}|${choice.locale}`) ?? null);
const choice = reactive({ template: "visitor_mailer.invitation", locale: "fr" });
const form = reactive<EmailTemplateItem>({
  template: "",
  locale: "",
  subject: "",
  intro: "",
  outro: "",
  attach_plans: true,
  attach_policies: true,
  body_doc: null,
});
const bodyDirty = ref(false);
const editorKey = ref(0);
// Brouillons non enregistrés, par e-mail ET par langue (contrôle du 02/12 18h15) : changer d'e-mail ou de langue garde
// ce qui a été écrit ; il revient tel quel, marqué « non enregistré », jusqu'à Enregistrer ou Rétablir. Quitter l'écran
// avec un brouillon demande confirmation.
type Draft = { form: EmailTemplateItem; bodyDirty: boolean };
const drafts = reactive(new Map<string, Draft>());
const draftKey = (template: string, locale: string) => `${template}|${locale}`;
function saved(template: string, locale: string) {
  return state.value?.items.find((i) => i.template === template && i.locale === locale);
}
function isDirty() {
  if (!form.template) return false;
  const item = saved(form.template, form.locale);
  return (
    bodyDirty.value ||
    (form.subject ?? "") !== (item?.subject ?? "") ||
    form.attach_plans !== (item?.attach_plans ?? true) ||
    form.attach_policies !== (item?.attach_policies ?? true)
  );
}
function stash() {
  if (isDirty())
    drafts.set(draftKey(form.template, form.locale), {
      form: JSON.parse(JSON.stringify(form)) as EmailTemplateItem,
      bodyDirty: bodyDirty.value,
    });
  else if (form.template) drafts.delete(draftKey(form.template, form.locale));
}
function hasDraft(template: string, locale?: string) {
  return [...drafts.keys()].some((k) =>
    locale ? k === draftKey(template, locale) : k.startsWith(`${template}|`),
  );
}

// Groupes par destinataire, dans l'ordre où l'entité les cherche.
const GROUPS: [string, string[]][] = [
  ["visitors", ["visitor_mailer"]],
  ["hosts", ["host_mailer", "parcel_mailer"]],
  ["reception", ["reception_mailer"]],
  ["admins", ["admin_mailer", "security_mailer"]],
];
const groups = computed(() =>
  GROUPS.map(([key, mailers]) => ({
    key,
    templates: (state.value?.templates ?? []).filter((name) => mailers.includes(name.split(".")[0] ?? "")),
  })).filter((group) => group.templates.length),
);
function templateName(name: string) {
  return t(`app.notifications.templates.${name.replace(".", "_")}`);
}
const variables = computed(
  () => state.value?.variables_by_template?.[choice.template] ?? state.value?.variables ?? [],
);
const blocks = computed(() => state.value?.blocks?.[choice.template] ?? []);
const customized = computed(() =>
  state.value?.items.some((i) => i.template === choice.template && i.locale === choice.locale),
);
function isCustomized(name: string) {
  return state.value?.items.some((i) => i.template === name) ?? false;
}
function fill() {
  bodyError.value = null;
  subjectError.value = null;
  const draft = drafts.get(draftKey(choice.template, choice.locale));
  if (draft) {
    Object.assign(form, JSON.parse(JSON.stringify(draft.form)));
    bodyDirty.value = draft.bodyDirty;
    editorKey.value += 1;
    preview.value = null;
    return;
  }
  const item = saved(choice.template, choice.locale);
  Object.assign(form, {
    template: choice.template,
    locale: choice.locale,
    subject: item?.subject ?? "",
    intro: item?.intro ?? "",
    outro: item?.outro ?? "",
    attach_plans: item?.attach_plans ?? true,
    attach_policies: item?.attach_policies ?? true,
    body_doc: state.value?.defaults?.[choice.template]?.[choice.locale] ?? null,
  });
  bodyDirty.value = false;
  editorKey.value += 1;
  preview.value = null;
}
async function load() {
  try {
    state.value = await api<EmailTemplatesState>("/app/admin/email_templates");
    if (!state.value.locales.includes(choice.locale)) choice.locale = state.value.locales[0] ?? "fr";
    fill();
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
async function call(path: string, init: Parameters<typeof api>[1], done?: string) {
  error.value = null;
  bodyError.value = null;
  subjectError.value = null;
  notice.value = null;
  try {
    const result = await api<unknown>(path, init);
    if (done) notice.value = t(done);
    return result;
  } catch (e) {
    const message = errorMessage(e, t("common.error"), t("app.forbidden"));
    const payload =
      e instanceof ApiError && e.status === 422
        ? (e.payload as { fields?: unknown; details?: unknown } | null)
        : null;
    const refused = (Array.isArray(payload?.fields) ? (payload.fields as EmailFieldRefusal[]) : []).filter(
      (f) => f?.field === "subject" || f?.field === "body",
    );
    if (!refused.length) {
      error.value = message;
      return null;
    }
    for (const f of refused) {
      if (f.field === "subject") subjectError.value = f.message || message;
      else bodyError.value = f.message || message;
    }
    // Les autres phrases (introduction, conclusion…) restent en bas, sans marque (revue eb-m3).
    const rest = Array.isArray(payload?.details) ? (payload.details as string[]) : [];
    error.value = rest.length ? rest.join(" ") : null;
    // Le premier champ refusé dans l'ordre de l'écran (l'objet est au-dessus du corps) ; curseur au début pour un texte
    // trop long seulement (gt-m2).
    const first = refused.find((f) => f.field === "subject") ?? refused[0]!;
    await nextTick();
    await goToRefusedField(
      first.field === "subject" ? "email_subject" : "email_body",
      null,
      first.code === "too_long",
    );
    return null;
  }
}
function payload() {
  const { body_doc: body, ...rest } = form;
  return bodyDirty.value ? { ...rest, body_doc: body } : rest;
}
async function save() {
  if (!window.confirm(t("app.email_templates.confirm_save"))) return;
  if (
    await call(
      "/app/admin/email_templates",
      { method: "PUT", body: JSON.stringify({ email_template: payload() }) },
      "app.email_templates.saved",
    )
  ) {
    drafts.delete(draftKey(form.template, form.locale));
    await load();
  }
}
async function reset() {
  if (!window.confirm(t("app.email_templates.confirm_reset"))) return;
  await call(
    "/app/admin/email_templates",
    { method: "DELETE", body: JSON.stringify({ template: choice.template, locale: choice.locale }) },
    "app.email_templates.reset_done",
  );
  drafts.delete(draftKey(choice.template, choice.locale));
  await load();
}
// Choisir un e-mail : sur une colonne (390, 768), l'e-mail choisi est amené à l'écran, titre focalisé (geste réel 20h04,
// N6 : l'éditeur restait 1 500 px plus bas, le choix semblait sans effet).
const formEl = ref<HTMLElement | null>(null);
const formTitle = ref<HTMLElement | null>(null);
async function choose(name: string) {
  choice.template = name;
  await nextTick();
  // À toute largeur, dès que le titre de l'e-mail choisi n'est pas à l'écran (regeste de e8f3d51d : à 1440, un e-mail
  // du bas de la liste laissait le titre au-dessus de la fenêtre).
  const title = formTitle.value?.getBoundingClientRect();
  const header = stickyTopInset(); // bandeau de démonstration compris (relecture2 15h10)
  if (title && (title.top < header || title.bottom > window.innerHeight)) {
    formEl.value?.scrollIntoView({ block: "start" });
    formTitle.value?.focus({ preventScroll: true });
  }
}
// Aperçu sous le formulaire, dans la colonne de l'e-mail, et amené à l'écran (E-M1 : il s'ouvrait sous la liste).
const previewPanel = ref<HTMLElement | null>(null);
async function showPreview() {
  preview.value = (await call("/app/admin/email_templates/preview", {
    method: "POST",
    body: JSON.stringify({ email_template: { ...form } }),
  })) as typeof preview.value;
  await nextTick();
  previewPanel.value?.scrollIntoView({ block: "start" });
  previewPanel.value?.focus({ preventScroll: true });
}
// Champ corrigé : sa phrase de refus tombe dès la saisie (revue ap-m5, comme l'onglet « Textes » du Studio).
function editBody(doc: RichDoc) {
  form.body_doc = doc;
  bodyDirty.value = true;
  bodyError.value = null;
}
function editSubject(value: string) {
  form.subject = value;
  subjectError.value = null;
}
watch(
  () => [choice.template, choice.locale],
  () => {
    stash();
    fill();
    preview.value = null;
  },
);
watch(
  () => [choice.template, choice.locale, state.value !== null] as const,
  ([template, locale, ready]) => {
    if (ready && template) void loadDefaultSubject(template, locale);
  },
  { immediate: true },
);
const unsaved = () => {
  stash();
  return drafts.size > 0;
};
onBeforeRouteLeave(() => (unsaved() ? window.confirm(t("app.email_templates.confirm_leave")) : true));
function beforeUnload(event: BeforeUnloadEvent) {
  if (unsaved()) event.preventDefault();
}
onMounted(() => {
  window.addEventListener("beforeunload", beforeUnload);
  void load();
});
onBeforeUnmount(() => window.removeEventListener("beforeunload", beforeUnload));
</script>
<template>
  <section class="panel" data-testid="email-templates">
    <h1>{{ t("app.email_templates.title") }}</h1>
    <p class="muted">{{ t("app.email_templates.intro", { count: state?.templates.length ?? 0 }) }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <div v-if="state" class="email-studio">
      <nav class="email-list" :aria-label="t('app.email_templates.list')">
        <template v-for="group in groups" :key="group.key">
          <h2 class="email-list-group">{{ t(`app.email_templates.groups.${group.key}`) }}</h2>
          <ul>
            <li v-for="name in group.templates" :key="name">
              <button
                type="button"
                class="email-list-item"
                :aria-current="choice.template === name ? 'true' : undefined"
                :data-template="name"
                @click="choose(name)"
              >
                {{ templateName(name) }}
                <span v-if="isCustomized(name)" class="tag">{{ t("app.email_templates.customized") }}</span>
                <span v-if="hasDraft(name)" class="tag tag--warn" data-testid="email-draft">{{
                  t("app.email_templates.unsaved")
                }}</span>
              </button>
            </li>
          </ul>
        </template>
      </nav>
      <form ref="formEl" class="form email-form" @submit.prevent="save">
        <h2 ref="formTitle" tabindex="-1" class="email-form-title">{{ templateName(choice.template) }}</h2>
        <label>
          {{ t("app.email_templates.locale") }}
          <select v-model="choice.locale" name="locale">
            <option v-for="locale in state.locales" :key="locale" :value="locale">
              {{ locale.toUpperCase()
              }}{{ hasDraft(choice.template, locale) ? ` — ${t("app.email_templates.unsaved")}` : "" }}
            </option>
          </select>
        </label>
        <label for="email-subject">{{ t("app.email_templates.subject") }}</label>
        <div data-testid="rich-email_subject">
          <p
            v-if="subjectError"
            id="email_subject-error"
            class="flash flash--alert rt-field-error"
            role="alert"
          >
            {{ subjectError }}
          </p>
          <SubjectField
            id="email-subject"
            :key="`subject-${editorKey}`"
            :model-value="form.subject ?? ''"
            :variables="variables"
            :label="t('app.email_templates.subject')"
            :placeholder="defaultSubject ?? t('app.email_templates.default')"
            :invalid="!!subjectError"
            :described-by="subjectError ? 'email_subject-error' : null"
            @update:model-value="editSubject"
          />
        </div>
        <!-- Objet par défaut toujours montré : on sait ce qui partira si le champ reste vide (E-M2). -->
        <p class="muted" data-testid="email-default-subject">
          {{ t("app.email_templates.default_subject") }}
          <q v-if="defaultSubject">{{ defaultSubject }}</q>
          <span v-else>{{ t("common.loading") }}</span>
        </p>
        <p class="muted">{{ t("app.email_templates.body_help") }}</p>
        <div data-testid="rich-email_body">
          <p v-if="bodyError" id="email_body-error" class="flash flash--alert rt-field-error" role="alert">
            {{ bodyError }}
          </p>
          <RichTextEditor
            v-if="form.body_doc"
            :id="`email-body-${choice.locale}`"
            :key="editorKey"
            :model-value="form.body_doc"
            profile="email"
            :context="`email.${choice.template}`"
            :label="t('app.email_templates.body')"
            :lang="choice.locale"
            :smart-blocks="blocks"
            :invalid="!!bodyError"
            :described-by="bodyError ? 'email_body-error' : null"
            @update:model-value="editBody"
          />
        </div>
        <template v-if="choice.template === 'visitor_mailer.invitation'">
          <label class="check">
            <input v-model="form.attach_plans" type="checkbox" name="attach_plans" />
            {{ t("app.email_templates.attach_plans") }}
          </label>
          <label class="check">
            <input v-model="form.attach_policies" type="checkbox" name="attach_policies" />
            {{ t("app.email_templates.attach_policies") }}
          </label>
        </template>
        <div class="actions">
          <button type="submit" class="button">{{ t("app.save") }}</button>
          <button type="button" class="button button--small" @click="showPreview">
            {{ t("app.email_templates.preview") }}
          </button>
          <button v-if="customized" type="button" class="link" @click="reset">
            {{ t("app.email_templates.reset") }}
          </button>
        </div>
        <p class="muted">{{ t("app.email_templates.next_sends") }}</p>
        <!-- Près du bouton : en haut du panneau, le message restait hors de l'écran (audit neutre du 26/11). -->
        <p v-if="notice" role="status" class="flash flash--notice">{{ notice }}</p>
        <!-- L'échec aussi, près du bouton. -->
        <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
        <section
          v-if="preview"
          ref="previewPanel"
          class="panel email-preview"
          data-testid="email-preview"
          tabindex="-1"
          :aria-label="t('app.email_templates.preview')"
        >
          <h3>{{ preview.subject ?? t("app.email_templates.default") }}</h3>
          <!-- HTML rendu et assaini par le serveur (RichText::HtmlRenderer : classes seulement, valeurs échappées). -->
          <!-- eslint-disable-next-line vue/no-v-html -->
          <div v-if="preview.body" v-html="preview.body" />
        </section>
      </form>
    </div>
  </section>
</template>
