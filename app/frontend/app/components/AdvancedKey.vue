<script setup lang="ts">
import { ref } from "vue";
import { useI18n } from "vue-i18n";
// Identifiant interne d'un objet d'administration (type, champ, document demandé, rôle, point de rassemblement,
// entrée) : proposé d'après le nom par l'écran, replié sous « Avancé », jamais au premier plan.
// Un identifiant refusé par le navigateur (format, vide) ouvre son repli : le champ redevient visible et focalisable.
const props = withDefaults(
  defineProps<{
    id: string;
    label: string;
    hint?: string;
    pattern?: string;
    maxlength?: number;
    required?: boolean;
    readonly?: boolean;
    name?: string;
  }>(),
  {
    hint: undefined,
    pattern: undefined,
    maxlength: undefined,
    required: false,
    readonly: false,
    name: undefined,
  },
);
const model = defineModel<string>({ required: true });
const { t } = useI18n();
const details = ref<HTMLDetailsElement | null>(null);
function reveal() {
  if (details.value) details.value.open = true;
}
</script>
<template>
  <details ref="details" class="advanced" data-testid="advanced">
    <summary>{{ t("app.admin.advanced_key") }}</summary>
    <div class="field">
      <label :for="props.id">{{ props.label }}</label>
      <input
        :id="props.id"
        v-model="model"
        :name="props.name"
        :pattern="props.pattern"
        :maxlength="props.maxlength"
        :required="props.required"
        :readonly="props.readonly"
        :aria-describedby="props.hint ? `${props.id}-hint` : undefined"
        autocomplete="off"
        @invalid="reveal"
      />
      <p v-if="props.hint" :id="`${props.id}-hint`" class="muted small">{{ props.hint }}</p>
    </div>
  </details>
</template>
