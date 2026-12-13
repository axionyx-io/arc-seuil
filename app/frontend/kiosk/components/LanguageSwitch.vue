<script setup lang="ts">
import { useI18n } from "vue-i18n";
import { languageName } from "@/lib/i18n";
// Choix de la langue (KIO-02) : boutons ≥ 44 px (§7.5) ; nom de chaque langue lu dans son fichier (« language_name »).
const props = defineProps<{ locales: readonly string[]; modelValue: string }>();
const emit = defineEmits<{ (e: "update:modelValue", value: string): void }>();
const { t } = useI18n();
function choose(locale: string) {
  if (locale !== props.modelValue) emit("update:modelValue", locale);
}
</script>

<template>
  <nav class="lang" :aria-label="t('kiosk.language')">
    <button
      v-for="locale in locales"
      :key="locale"
      type="button"
      class="lang__button"
      :class="{ 'lang__button--active': locale === modelValue }"
      :aria-pressed="locale === modelValue"
      :lang="locale"
      @click="choose(locale)"
    >
      {{ languageName(locale) }}
    </button>
  </nav>
</template>
