<script setup lang="ts">
import FileInput from "@/components/FileInput.vue";
import { SUPPORTED_LOCALES } from "@/lib/i18n";
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref } from "vue";
import { useI18n } from "vue-i18n";
import { onBeforeRouteLeave, onBeforeRouteUpdate, useRouter } from "vue-router";
import { api, ApiError, errorMessage } from "@/lib/api";
import { goToRefusedField } from "@/lib/rich_text/go_to_refused";
import { scrollBelowSticky } from "@/lib/scroll_below_sticky";
import TranslationsField from "@/app/components/TranslationsField.vue";
import RichTranslationsField from "@/app/components/rich_text/RichTranslationsField.vue";
import type { RichDoc } from "@/lib/rich_text/schema";
import { diffDocs, diffWords, type Part } from "@/lib/rich_text/diff";
import { parseMarkdownPolicy } from "@/lib/markdownPolicy";
import type { PolicyRow, Translations } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Rédaction d'un règlement (ADM-07, V2 point 15) : titre par langue, texte par langue dans l'éditeur type Word (contenu
// riche SeuilDoc, ADR-0030), validité de la signature ; changer le texte crée la version suivante. Le corps n'est envoyé
// que s'il a été modifié : réenregistrer une version signée sans toucher au texte ne demande aucune nouvelle signature.
// L'aperçu est le HTML rendu par le serveur.
const props = defineProps<{ id: string }>();
const { t, te } = useI18n();
const router = useRouter();
const locales = SUPPORTED_LOCALES; // langues = fichiers présents (KIO-02, lib/i18n.ts)
const creating = computed(() => props.id === "new");
const policy = ref<PolicyRow | null>(null);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const saved = ref(false);
// Version créée par l'enregistrement d'une version signée (M3) : dite après coup, en plus de la confirmation avant.
const createdVersion = ref<number | null>(null);
// Avis après enregistrement, qui suit l'état RÉEL (geste réel 20h04, N3) ; amené à l'écran (N4).
const savedNotice = ref<string | null>(null);
const savedEl = ref<HTMLElement | null>(null);
const errorEl = ref<HTMLElement | null>(null);
async function showSaved(text: string) {
  saved.value = true;
  savedNotice.value = text;
  await nextTick();
  savedEl.value?.scrollIntoView({ block: "center" });
  savedEl.value?.focus({ preventScroll: true });
}
function noticeFor(row: PolicyRow, created: boolean): string {
  if (!row.active && !row.in_force)
    return created
      ? t("app.admin.policy_version_created_inactive", { version: row.version })
      : t("app.admin.policy_none_in_force_saved");
  return created ? t("app.admin.policy_version_created", { version: row.version }) : t("app.saved");
}
const previewLocale = ref<string>("fr");
const form = reactive({
  kind: "internal" as PolicyRow["kind"],
  title_i18n: {} as Translations,
  body_doc: {} as Record<string, RichDoc | null>,
  validity_days: 365,
  active: true,
});
const documentFile = ref<File | null>(null);
const bodyDirty = ref(false);
// Refus du TEXTE (réponse « field: "body" », lot du 11/12, item 13) : posé sur l'éditeur, qui est amené à l'écran avec
// sa légende ; il tombe dès que le texte est corrigé, comme sur la fiche du site.
const bodyError = ref<string | null>(null);
function editBody(value: Record<string, RichDoc | null>) {
  form.body_doc = value;
  bodyDirty.value = true;
  bodyError.value = null;
}
// Reprise d'un règlement exporté d'une autre solution (migration SaaS) : un fichier Markdown par langue.
const markdownLocale = ref<string>("fr");
const markdownMessage = ref<string | null>(null);
async function loadMarkdown(event: Event) {
  const input = event.target as HTMLInputElement;
  const file = input.files?.[0];
  input.value = "";
  if (!file) return;
  const result = parseMarkdownPolicy(await file.arrayBuffer());
  if (!result.ok) {
    markdownMessage.value = t(`app.admin.policy_markdown_import.errors.${result.error}`);
    return;
  }
  try {
    const converted = await api<{ doc: RichDoc }>("/app/admin/rich_text/preview", {
      method: "POST",
      body: JSON.stringify({ profile: "long", context: "policy", markdown: result.body }),
    });
    editBody({ ...form.body_doc, [markdownLocale.value]: converted.doc });
  } catch (e) {
    markdownMessage.value = errorMessage(e, t("common.error"), t("app.forbidden"), t("common.not_found"));
    return;
  }
  if (result.title) form.title_i18n = { ...form.title_i18n, [markdownLocale.value]: result.title };
  markdownMessage.value = t("app.admin.policy_markdown_import.done", { name: file.name });
}
// Forme comparable d'un corps : attributs nuls ou vides retirés (l'éditeur écrit textAlign: null là où le serveur omet).
function canon(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(canon);
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>).sort(([a], [b]) =>
      a.localeCompare(b),
    )) {
      const c = canon(v);
      if (
        c === null ||
        c === undefined ||
        (typeof c === "object" && !Array.isArray(c) && !Object.keys(c as object).length)
      )
        continue;
      out[k] = c;
    }
    return out;
  }
  return value;
}
const loadedBody = ref("");
function fill(row: PolicyRow) {
  policy.value = row;
  loadedBody.value = JSON.stringify(canon(row.body_doc ?? {}));
  Object.assign(form, {
    kind: row.kind,
    title_i18n: { ...row.title_i18n },
    body_doc: { ...(row.body_doc ?? {}) },
    validity_days: row.validity_days,
    active: row.active,
  });
}
// Contenu soumis à signature modifié ? (titre, texte, validité, document) : ce qui fait naître la version suivante.
function bodyChanged() {
  return bodyDirty.value && JSON.stringify(canon(form.body_doc)) !== loadedBody.value;
}
function contentChanged() {
  const row = policy.value;
  if (!row) return false;
  const titles = locales.some((l) => (form.title_i18n[l] ?? "") !== (row.title_i18n?.[l] ?? ""));
  const body = bodyDirty.value && JSON.stringify(canon(form.body_doc)) !== loadedBody.value;
  return body || titles || form.validity_days !== row.validity_days || !!documentFile.value;
}
async function save() {
  error.value = null;
  bodyError.value = null;
  saved.value = false;
  createdVersion.value = null;
  // Le message dit ce qui va VRAIMENT se passer (N3) : « Actif » décoché sur la version en vigueur = plus rien en
  // vigueur ; sinon, version signée modifiée = nouvelle version à signer de nouveau (M3).
  const row = policy.value;
  const changed = contentChanged();
  const signedNext = !!row && (row.signatures_count > 0 || !!row.published) && changed;
  if (row && row.active && !form.active) {
    const message = t("app.admin.policy_deactivate_confirm", {
      kind: t(`app.admin.policy_kinds.${row.kind}`),
      next: signedNext || bodyChanged() ? row.version + 1 : row.version,
    });
    if (!window.confirm(message)) return;
  } else if (signedNext) {
    const message = t("app.admin.policy_resign_confirm", {
      count: row.signatures_count,
      next: row.version + 1,
    });
    if (!window.confirm(message)) return;
  }
  try {
    const body = new FormData();
    if (creating.value) body.append("policy[kind]", form.kind);
    body.append("policy[validity_days]", String(form.validity_days));
    body.append("policy[active]", String(form.active));
    for (const locale of locales) {
      if (form.title_i18n[locale])
        body.append(`policy[title_i18n][${locale}]`, form.title_i18n[locale] ?? "");
    }
    if (bodyDirty.value || creating.value) body.append("policy[body_doc]", JSON.stringify(form.body_doc));
    // Révision ouverte (c3) : deux éditeurs ne s'écrasent plus, le second reçoit 409 « modifié par quelqu'un d'autre ».
    const seen = policy.value?.revision;
    if (!creating.value && seen) body.append("revision", seen);
    if (documentFile.value) body.append("document", documentFile.value);
    const path = creating.value ? "/app/admin/policies" : `/app/admin/policies/${props.id}`;
    const row = (await api<{ policy: PolicyRow }>(path, { method: creating.value ? "POST" : "PATCH", body }))
      .policy;
    const previous = policy.value;
    fill(row);
    bodyDirty.value = false;
    documentFile.value = null;
    if (previous && row.version !== previous.version) createdVersion.value = row.version;
    const notice = noticeFor(row, !!createdVersion.value);
    // Nouvelle version = nouvelle adresse : l'écran se recharge ; l'avis passe par l'état de la navigation (sinon il
    // disparaissait avec l'ancien écran, comme « Enregistré » avant le 02/12).
    if (row.public_id !== props.id)
      await router.replace({ path: `/admin/policies/${row.public_id}`, state: { policyNotice: notice } });
    else await showSaved(notice);
  } catch (e) {
    const message = errorMessage(e, t("common.error"), t("app.forbidden"), t("common.not_found"));
    if (e instanceof ApiError && (e.payload as { field?: unknown } | null)?.field === "body") {
      bodyError.value = message;
      await nextTick();
      await goToRefusedField("policy_body", null, false);
      return;
    }
    error.value = message;
    // Refus amené à l'écran sous ce qui est collé en haut, comme les autres refus (relecture2 15h10 : règlement
    // sans titre à 1280×800, message sous le bord bas).
    await nextTick();
    if (errorEl.value) scrollBelowSticky(errorEl.value);
  }
}
async function load() {
  if (creating.value) return;
  try {
    fill((await api<{ policy: PolicyRow }>(`/app/admin/policies/${props.id}`)).policy);
    loadError.value = null;
    const state = window.history.state as { policyNotice?: string | null } | null;
    if (state?.policyNotice) {
      window.history.replaceState({ ...state, policyNotice: null }, "");
      await showSaved(state.policyNotice);
    }
    compareWith.value = defaultComparison();
    if (compareWith.value) await loadComparison();
  } catch (e) {
    loadError.value = e;
  }
}
onMounted(load);

// Modifications non enregistrées (l6, Axionyx 03h35) : fermer l'onglet, recharger, ou un fichier lâché hors de l'éditeur
// que le navigateur ouvrirait, demandent confirmation au lieu de perdre le texte en silence.
function unsaved() {
  // Pas encore enregistré (création) : tout ce qui est saisi ; ensuite : l'écart avec la version lue du serveur.
  if (!policy.value)
    return bodyDirty.value || locales.some((l) => !!form.title_i18n[l]) || !!documentFile.value;
  return contentChanged() || form.active !== policy.value.active; // la case Actif aussi (l11)
}
function beforeUnload(event: BeforeUnloadEvent) {
  if (unsaved()) event.preventDefault();
}
// Clic du menu ou de « Retour » dans l'application (l7, Axionyx 03h44) : même question que l'écran des e-mails.
const confirmLeave = () => (unsaved() ? window.confirm(t("app.admin.policy_confirm_leave")) : true);
onBeforeRouteLeave(confirmLeave);
// Passer d'une version à l'autre reste sur la même route (/admin/policies/:id) : même question (l11, Axionyx 03h53).
onBeforeRouteUpdate(confirmLeave);
onMounted(() => window.addEventListener("beforeunload", beforeUnload));
onBeforeUnmount(() => window.removeEventListener("beforeunload", beforeUnload));

// Remettre en vigueur une ancienne version (N5, tranché par Axionyx) : une NOUVELLE version naît avec son contenu,
// après la même confirmation de re-signature ; l'ancienne n'est jamais modifiée.
const restoring = ref(false);
async function restore() {
  const row = policy.value;
  if (!row || restoring.value) return;
  const next = Math.max(...(row.versions ?? []).map((v) => v.version), row.version) + 1;
  if (!window.confirm(t("app.admin.policy_restore_confirm", { version: row.version, next }))) return;
  error.value = null;
  restoring.value = true;
  try {
    // Version de travail vue (c7) : un double envoi est refusé (409), un seul nouveau numéro.
    const body = new FormData();
    body.append("working", row.latest?.public_id ?? "");
    const restored = (
      await api<{ policy: PolicyRow }>(`/app/admin/policies/${row.public_id}/restore`, {
        method: "POST",
        body,
      })
    ).policy;
    await router.replace({
      path: `/admin/policies/${restored.public_id}`,
      state: {
        policyNotice: t("app.admin.policy_restored", { version: restored.version, from: row.version }),
      },
    });
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"), t("common.not_found"));
  } finally {
    restoring.value = false;
  }
}

// Comparaison avec une autre version (M1) : par défaut, une version remplacée se compare à la version en vigueur, et la
// dernière version à la précédente. Bloc par bloc puis mot à mot, par langue ; titre et validité aussi.
const compareWith = ref<string>("");
const compareLocale = ref<string>("fr");
const other = ref<PolicyRow | null>(null);
const otherVersions = computed(() =>
  (policy.value?.versions ?? []).filter((v) => v.public_id !== policy.value?.public_id),
);
function defaultComparison() {
  const row = policy.value;
  if (!row?.versions?.length) return "";
  if (row.superseded) return row.latest?.public_id ?? "";
  return row.versions.find((v) => v.version < row.version)?.public_id ?? "";
}
async function loadComparison() {
  other.value = compareWith.value
    ? (await api<{ policy: PolicyRow }>(`/app/admin/policies/${compareWith.value}`)).policy
    : null;
}
// Ancienne version d'abord, nouvelle ensuite : « ajouté » = ce que la plus récente apporte.
const ordered = computed(() => {
  const a = other.value;
  const b = policy.value;
  if (!a || !b) return null;
  return a.version < b.version ? { older: a, newer: b } : { older: b, newer: a };
});
const comparison = computed(() => {
  const pair = ordered.value;
  if (!pair) return null;
  const loc = compareLocale.value;
  return {
    title: diffWords(pair.older.title_i18n?.[loc] ?? "", pair.newer.title_i18n?.[loc] ?? ""),
    validity:
      pair.older.validity_days === pair.newer.validity_days
        ? null
        : [pair.older.validity_days, pair.newer.validity_days],
    rows: diffDocs(pair.older.body_doc?.[loc] ?? null, pair.newer.body_doc?.[loc] ?? null, (key) =>
      t(`app.rich_text.variables.${key.replace(".", "_")}`),
    ),
  };
});
// Mise en forme d'un passage comparé : mêmes classes que le rendu (rich_text.css), et nommée en clair (N2).
function partClass(part: Part) {
  return part.marks.map((m) => {
    const [type, value] = m.split(":");
    if (type === "bold") return "rt-b";
    if (type === "italic") return "rt-i";
    if (type === "underline") return "rt-u";
    if (type === "strike") return "rt-s";
    if (type === "color") return `rt-c-${value}`;
    if (type === "highlight") return `rt-hl-${value}`;
    if (type === "size") return `rt-s-${value}`;
    if (type === "font") return `rt-f-${value}`;
    if (type === "variable") return "rt-var rt-var-chip"; // pastille, comme dans l'éditeur
    return "";
  });
}
function formatLabel(marks: string[]): string {
  marks = marks.filter((m) => m !== "variable"); // une pastille n'est pas une mise en forme
  if (!marks.length) return t("app.admin.policy_compare.format.none");
  return marks
    .map((m) => {
      const i = m.indexOf(":");
      const type = i < 0 ? m : m.slice(0, i);
      const value = i < 0 ? "" : m.slice(i + 1);
      const key = `app.admin.policy_compare.format.${type}`;
      return te(key) ? t(key, { value }) : m;
    })
    .join(", ");
}
const unchanged = computed(
  () =>
    comparison.value?.rows.every((r) => r.op === "eq") &&
    comparison.value.title.every((p) => p.op === "eq") &&
    !comparison.value.validity,
);
</script>
<template>
  <section class="panel" data-testid="policy-edit">
    <h1>
      {{ creating ? t("app.admin.new_policy") : policy?.title }}
      <span v-if="policy" class="tag">v{{ policy.version }}</span>
    </h1>
    <LoadFailed v-if="loadError" :error="loadError" not-found @retry="load" />
    <!-- Version remplacée (M2) : lecture seule, dit clairement, avec le lien vers la version en vigueur. -->
    <div v-if="policy?.superseded" class="flash flash--notice" role="note" data-testid="policy-superseded">
      <p>
        {{
          t(policy.latest?.active ? "app.admin.policy_superseded" : "app.admin.policy_superseded_none", {
            version: policy.version,
            latest: policy.latest?.version,
            count: policy.signatures_count,
          })
        }}
      </p>
      <p class="policy-superseded-actions">
        <RouterLink :to="`/admin/policies/${policy.latest?.public_id}`">{{
          t("app.admin.policy_open_latest", { latest: policy.latest?.version })
        }}</RouterLink>
        <button
          type="button"
          class="button button--small"
          data-testid="policy-restore"
          :disabled="restoring"
          @click="restore"
        >
          {{ t("app.admin.policy_restore") }}
        </button>
      </p>
      <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    </div>
    <!-- Aucun règlement de ce type en vigueur (N3) : dit en permanence, les visiteurs ne signent rien. -->
    <p
      v-if="policy && policy.in_force === false"
      class="flash flash--alert"
      role="note"
      data-testid="policy-none-in-force"
    >
      {{ t("app.admin.policy_none_in_force", { kind: t(`app.admin.policy_kinds.${policy.kind}`) }) }}
    </p>
    <!-- Version signée en vigueur (M3) : dit en permanence, et confirmé avant d'enregistrer un changement. -->
    <p
      v-if="policy && !policy.superseded && (policy.signatures_count > 0 || policy.published)"
      class="flash flash--notice"
      role="note"
      data-testid="policy-signed-banner"
    >
      {{ t("app.admin.policy_signed_banner", { count: policy.signatures_count, next: policy.version + 1 }) }}
    </p>
    <form v-if="creating || (policy && !policy.superseded)" class="form" @submit.prevent="save">
      <div class="field">
        <label for="policy-kind">{{ t("app.admin.policy_kind") }}</label>
        <select id="policy-kind" v-model="form.kind" :disabled="!creating">
          <option v-for="kind in ['internal', 'safety', 'privacy']" :key="kind" :value="kind">
            {{ t(`app.admin.policy_kinds.${kind}`) }}
          </option>
        </select>
      </div>
      <TranslationsField
        v-model="form.title_i18n"
        name="policy_title"
        :label="t('app.admin.policy_title')"
        :locales="locales"
        :maxlength="200"
      />
      <RichTranslationsField
        :model-value="form.body_doc"
        name="policy_body"
        :label="t('app.admin.policy_body')"
        :locales="locales"
        profile="long"
        context="policy"
        :error="bodyError"
        @update:model-value="editBody"
      />
      <p class="muted">{{ t("app.admin.policy_markdown_help") }}</p>
      <fieldset class="fieldset" data-testid="policy-markdown-import">
        <legend>{{ t("app.admin.policy_markdown_import.title") }}</legend>
        <div class="field">
          <label for="policy-markdown-locale">{{ t("app.admin.policy_markdown_import.locale") }}</label>
          <select id="policy-markdown-locale" v-model="markdownLocale">
            <option v-for="locale in locales" :key="locale" :value="locale">
              {{ locale.toUpperCase() }}
            </option>
          </select>
        </div>
        <div class="field">
          <label for="policy-markdown-file">{{ t("app.admin.policy_markdown_import.file") }}</label>
          <FileInput
            id="policy-markdown-file"
            accept=".md,.markdown,.txt,text/markdown,text/plain"
            @change="loadMarkdown"
          />
        </div>
        <p v-if="markdownMessage" role="status" class="muted" data-testid="policy-markdown-message">
          {{ markdownMessage }}
        </p>
      </fieldset>
      <div class="field">
        <label for="policy-validity">{{ t("app.admin.validity_days") }}</label>
        <input id="policy-validity" v-model.number="form.validity_days" type="number" min="1" max="3650" />
      </div>
      <label class="check"><input v-model="form.active" type="checkbox" /> {{ t("app.admin.active") }}</label>
      <div v-if="form.kind === 'safety'" class="field">
        <label for="policy-document">{{ t("app.admin.safety_document") }}</label>
        <!-- Version déjà signée : jamais modifiée sur place (preuve des signatures, relecture b04) ; dit avant l'envoi
             (audit neutre du 26/11 : « joindre un PDF crée une nouvelle version »). -->
        <p v-if="policy && policy.signatures_count > 0" class="muted" data-testid="signed-version-note">
          {{
            t("app.admin.signed_version_note", { count: policy.signatures_count, next: policy.version + 1 })
          }}
        </p>
        <p v-if="policy?.document" class="muted">
          <a :href="`/app/admin/policies/${policy.public_id}/document`">{{ policy.document }}</a>
        </p>
        <FileInput
          id="policy-document"
          accept="application/pdf"
          @change="documentFile = ($event.target as HTMLInputElement).files?.[0] ?? null"
        />
      </div>
      <button type="submit" class="button">{{ t("app.save") }}</button>
      <!-- Retour à côté du bouton (en haut d'un long formulaire, hors de vue). -->
      <p
        v-if="saved"
        ref="savedEl"
        role="status"
        tabindex="-1"
        class="flash flash--notice"
        data-testid="policy-saved"
      >
        {{ savedNotice ?? t("app.saved") }}
      </p>
      <p v-if="error" ref="errorEl" role="alert" class="flash flash--alert" data-testid="policy-error">
        {{ error }}
      </p>
    </form>
    <section v-if="policy && otherVersions.length" class="policy-compare" data-testid="policy-compare">
      <h2>{{ t("app.admin.policy_compare.title") }}</h2>
      <div class="policy-compare-bar">
        <div class="field">
          <label for="policy-compare-with">{{ t("app.admin.policy_compare.with") }}</label>
          <select id="policy-compare-with" v-model="compareWith" @change="loadComparison">
            <option value="">{{ t("app.admin.policy_compare.none") }}</option>
            <option v-for="v in otherVersions" :key="v.public_id" :value="v.public_id">
              {{
                t("app.admin.policy_compare.version", {
                  version: v.version,
                  state: v.active ? t("app.admin.policy_compare.in_force") : "",
                  count: v.signatures_count,
                })
              }}
            </option>
          </select>
        </div>
        <div class="field">
          <label for="policy-compare-locale">{{ t("app.admin.policy_compare.locale") }}</label>
          <select id="policy-compare-locale" v-model="compareLocale">
            <option v-for="locale in locales" :key="locale" :value="locale">
              {{ locale.toUpperCase() }}
            </option>
          </select>
        </div>
      </div>
      <template v-if="comparison && ordered">
        <p class="muted">
          {{
            t("app.admin.policy_compare.legend", {
              older: ordered.older.version,
              newer: ordered.newer.version,
            })
          }}
        </p>
        <p v-if="unchanged" class="muted" data-testid="policy-compare-same">
          {{ t("app.admin.policy_compare.same") }}
        </p>
        <dl v-else class="policy-compare-meta">
          <template v-if="comparison.title.some((p) => p.op !== 'eq')">
            <dt>{{ t("app.admin.policy_title") }}</dt>
            <dd>
              <template v-for="(part, i) in comparison.title" :key="i">
                <ins v-if="part.op === 'add'">{{ part.text }}</ins>
                <del v-else-if="part.op === 'del'">{{ part.text }}</del>
                <span v-else>{{ part.text }}</span>
              </template>
            </dd>
          </template>
          <template v-if="comparison.validity">
            <dt>{{ t("app.admin.validity_days") }}</dt>
            <dd>
              <del>{{ comparison.validity[0] }}</del> → <ins>{{ comparison.validity[1] }}</ins>
            </dd>
          </template>
        </dl>
        <ol class="policy-diff rt" data-testid="policy-diff">
          <li v-for="(row, i) in comparison.rows" :key="i" :class="`policy-diff-${row.op}`" :data-op="row.op">
            <span class="visually-hidden">{{ t(`app.admin.policy_compare.ops.${row.op}`) }}</span>
            <template v-for="(part, j) in row.parts" :key="j">
              <ins v-if="part.op === 'add'" :class="partClass(part)">{{ part.text }}</ins>
              <del v-else-if="part.op === 'del'" :class="partClass(part)">{{ part.text }}</del>
              <span v-else :class="partClass(part)">{{ part.text }}</span>
            </template>
            <!-- Mise en forme seule changée (N2) : dite en clair, elle compte pour la signature. -->
            <ul
              v-if="row.formats?.length || row.block"
              class="policy-diff-formats"
              data-testid="policy-diff-format"
            >
              <li v-for="(f, k) in row.formats" :key="k">
                {{
                  t("app.admin.policy_compare.format_change", {
                    text: f.text,
                    before: formatLabel(f.before),
                    after: formatLabel(f.after),
                  })
                }}
              </li>
              <li v-if="row.block">
                {{
                  t("app.admin.policy_compare.block_change", {
                    before: formatLabel(row.block.before),
                    after: formatLabel(row.block.after),
                  })
                }}
              </li>
            </ul>
          </li>
        </ol>
      </template>
    </section>
    <section v-if="policy?.preview" class="policy-preview" data-testid="policy-preview">
      <h3>{{ t("app.admin.preview") }}</h3>
      <nav class="app-nav">
        <button
          v-for="locale in locales"
          :key="locale"
          type="button"
          class="link"
          :aria-pressed="previewLocale === locale"
          @click="previewLocale = locale"
        >
          {{ locale.toUpperCase() }}
        </button>
        <a
          v-for="locale in locales"
          :key="`pdf-${locale}`"
          :href="`/app/admin/policies/${policy.public_id}/pdf?lang=${locale}`"
          >PDF {{ locale.toUpperCase() }}</a
        >
      </nav>
      <!-- HTML produit par SafeMarkdown côté serveur : texte échappé puis liste blanche (plan §4.5). -->
      <!-- eslint-disable-next-line vue/no-v-html -->
      <div class="policy-body" v-html="policy.preview[previewLocale]" />
    </section>
  </section>
</template>
