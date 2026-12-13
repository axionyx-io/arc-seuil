<script setup lang="ts">
import type { Translations } from "@/app/types";
// Texte saisi par langue (FR/DE/EN, KIO-02) : un champ par langue proposée par l'entité.
const props = withDefaults(
  defineProps<{
    modelValue: Translations;
    locales: readonly string[];
    label: string;
    multiline?: boolean;
    maxlength?: number;
    name: string;
  }>(),
  { multiline: false, maxlength: 500 },
);
const emit = defineEmits<{ (e: "update:modelValue", value: Translations): void }>();
function update(locale: string, value: string) {
  emit("update:modelValue", { ...props.modelValue, [locale]: value });
}
</script>
<template>
  <fieldset class="translations">
    <legend>{{ label }}</legend>
    <div v-for="locale in locales" :key="locale" class="field">
      <label :for="`${name}-${locale}`">{{ label }} ({{ locale.toUpperCase() }})</label>
      <textarea
        v-if="multiline"
        :id="`${name}-${locale}`"
        :name="`${name}[${locale}]`"
        :lang="locale"
        :maxlength="maxlength"
        rows="3"
        :value="modelValue[locale] ?? ''"
        @input="update(locale, ($event.target as HTMLTextAreaElement).value)"
      />
      <input
        v-else
        :id="`${name}-${locale}`"
        :name="`${name}[${locale}]`"
        :lang="locale"
        :maxlength="maxlength"
        :value="modelValue[locale] ?? ''"
        @input="update(locale, ($event.target as HTMLInputElement).value)"
      />
    </div>
  </fieldset>
</template>
