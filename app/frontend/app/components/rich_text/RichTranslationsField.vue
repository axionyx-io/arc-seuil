<script setup lang="ts">
// Texte riche par langue (V2 point 15) : un onglet par langue de l'entité avec son état (complet, vide, mise en page
// différente du français), « Reprendre la mise en page du FR », « Voir avec un exemple », import PDF (point 16).
// Remplace TranslationsField pour les textes longs et courts ; les libellés d'une ligne gardent TranslationsField.
import { computed, ref } from "vue";
import { useI18n } from "vue-i18n";
import RichTextEditor from "./RichTextEditor.vue";
import { importsPdf, isBlank, outline, type Profile, type RichDoc } from "@/lib/rich_text/schema";

const props = withDefaults(
  defineProps<{
    modelValue: Record<string, RichDoc | null>;
    locales: readonly string[];
    label: string;
    name: string;
    profile: Profile;
    context: string;
    smartBlocks?: string[];
    placeholder?: string;
    // Import PDF (point 16, Axionyx) : MÊME prop que RichTextEditor ; le bouton émet import-pdf avec la langue
    // de l'onglet ouvert, le branchement appartient à l'écran qui monte le champ.
    importable?: boolean;
    // Refus du serveur pour CE champ (nommé : langue, longueur, limite), affiché sous lui.
    error?: string | null;
    // Bloc « Texte » de l'accueil : plafond de caractères et fond de la zone (RichTextEditor).
    maxChars?: number;
    ground?: string | null;
  }>(),
  // Import PDF (point 16) : sans valeur passée, décidé par le profil (importsPdf : partout sauf « layout »).
  {
    smartBlocks: () => [],
    placeholder: "",
    importable: undefined,
    error: null,
    maxChars: undefined,
    ground: null,
  },
);
const emit = defineEmits<{
  (e: "update:modelValue", value: Record<string, RichDoc | null>): void;
  (e: "import-pdf", locale: string): void;
}>();
const { t } = useI18n();

const current = ref(props.locales[0] ?? "fr");
const samples = ref(false);
const reference = computed(() => props.modelValue[props.locales[0] ?? "fr"] ?? null);
const canImport = computed(() => props.importable ?? importsPdf(props.profile));

type Status = "complete" | "empty" | "differs";
function status(locale: string): Status {
  const doc = props.modelValue[locale];
  if (isBlank(doc)) return "empty";
  if (locale !== props.locales[0] && !isBlank(reference.value) && outline(doc) !== outline(reference.value))
    return "differs";
  return "complete";
}

function update(locale: string, doc: RichDoc) {
  emit("update:modelValue", { ...props.modelValue, [locale]: doc });
}
function copyLayout() {
  if (!reference.value) return;
  update(current.value, JSON.parse(JSON.stringify(reference.value)) as RichDoc);
}
function onTabKey(event: KeyboardEvent, index: number) {
  if (!["ArrowLeft", "ArrowRight"].includes(event.key)) return;
  const next = (index + (event.key === "ArrowRight" ? 1 : -1) + props.locales.length) % props.locales.length;
  current.value = props.locales[next] ?? current.value;
  (event.currentTarget as HTMLElement).parentElement
    ?.querySelectorAll<HTMLElement>("[role=tab]")
    [next]?.focus();
}
</script>

<template>
  <fieldset class="rt-field" :data-testid="`rich-${name}`">
    <legend>{{ label }}</legend>
    <div class="rt-field-bar">
      <div class="rt-langs" role="tablist" :aria-label="t('app.rich_text.languages', { label })">
        <button
          v-for="(locale, index) in locales"
          :id="`${name}-tab-${locale}`"
          :key="locale"
          type="button"
          role="tab"
          class="rt-lang"
          :aria-selected="current === locale"
          :aria-controls="`${name}-panel`"
          :tabindex="current === locale ? 0 : -1"
          @click="current = locale"
          @keydown="onTabKey($event, index)"
        >
          {{ locale.toUpperCase() }}
          <span class="rt-lang-status" :class="`is-${status(locale)}`">{{
            t(`app.rich_text.status.${status(locale)}`)
          }}</span>
        </button>
      </div>
      <button
        v-if="current !== locales[0] && !isBlank(reference)"
        type="button"
        class="button button--small button--ghost"
        @click="copyLayout"
      >
        {{ t("app.rich_text.copy_layout", { locale: (locales[0] ?? "fr").toUpperCase() }) }}
      </button>
      <label class="check rt-samples">
        <input v-model="samples" type="checkbox" />
        {{ t("app.rich_text.show_samples") }}
      </label>
    </div>
    <!-- Au-dessus de l'éditeur (réserve du geste combiné du 08/12 09h11) : sous un champ plus haut que l'écran, le message
         restait hors de vue ; c'est lui que la page amène à l'écran. -->
    <p v-if="error" :id="`${name}-error`" class="flash flash--alert rt-field-error" role="alert">
      {{ error }}
    </p>
    <div :id="`${name}-panel`" role="tabpanel" :aria-labelledby="`${name}-tab-${current}`">
      <RichTextEditor
        :id="`${name}-${current}`"
        :key="`${current}-${samples}`"
        :model-value="modelValue[current] ?? null"
        :profile="profile"
        :context="context"
        :label="`${label} (${current.toUpperCase()})`"
        :lang="current"
        :placeholder="placeholder"
        :smart-blocks="smartBlocks"
        :show-samples="samples"
        :importable="canImport"
        :max-chars="maxChars"
        :ground="ground"
        :invalid="!!error"
        :described-by="error ? `${name}-error` : null"
        @update:model-value="update(current, $event)"
        @import-pdf="emit('import-pdf', current)"
      />
    </div>
  </fieldset>
</template>
