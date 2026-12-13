<script setup lang="ts">
import { computed, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import { useActionFeedback } from "@/lib/action_feedback";
import ActionFeedback from "@/components/ActionFeedback.vue";
import Icon from "@/components/Icon.vue";
import type { BadgeNumberFeedback } from "@/app/types";
// V2-13 (Axionyx 02/12 : « un simple champ texte et c'est l'accueil qui vient juste de [mettre le] numéro … du badge ») :
// numéro du badge remis par l'accueil à un visiteur présent, en mode « numéro » de l'entité (aucun appel Exos). Saisi et
// modifié depuis « Sur site » et la fiche de la visite ; chaque enregistrement est journalisé côté serveur
// (badge.number_set). Un numéro déjà remis à une autre personne présente du site est signalé (alerte, pas un refus).
// compact : cellule de tableau (« Sur site ») : bouton carré de 44 px (coche, libellé pour les lecteurs d'écran), champ
// court. Dans un tableau, le retour (confirmation, refus, doublon) n'est jamais posé dans la cellule (geste réel du 03/12 :
// tableau élargi, colonnes recouvertes) : il est rendu au parent (événement « feedback »), qui l'affiche au-dessus du
// tableau. draft (v-model:draft) : saisie en cours partagée entre deux champs du même passage (colonne « Badge » et colonne
// d'actions selon la largeur, contrôle de code c10).
const props = defineProps<{
  checkInId: string;
  number: string | null;
  name: string;
  compact?: boolean;
  draft?: string;
}>();
const emit = defineEmits<{
  saved: [number: string | null];
  feedback: [feedback: BadgeNumberFeedback];
  "update:draft": [value: string];
}>();
const { t } = useI18n();
const local = ref(props.number ?? "");
watch(
  () => props.number,
  (next) => (local.value = next ?? ""),
);
// Saisie : celle du parent s'il la partage (draft), sinon la sienne.
const value = computed({
  get: () => (props.draft !== undefined ? props.draft : local.value),
  set: (next: string) => {
    local.value = next;
    emit("update:draft", next);
  },
});
const duplicates = ref<string[]>([]);
const fb = useActionFeedback();
const key = `badge-number:${props.checkInId}`;
async function save() {
  duplicates.value = [];
  const number = value.value;
  const call = () =>
    api<{ badge_number: string | null; duplicates: string[] }>(
      `/app/check_ins/${props.checkInId}/badge_number`,
      {
        method: "PATCH",
        body: JSON.stringify({ badge_number: number }),
      },
    );
  const done = (r: { badge_number: string | null }) =>
    r.badge_number
      ? t("app.badges.number_saved", { number: r.badge_number, name: props.name })
      : t("app.badges.number_cleared", { name: props.name });
  if (props.compact) {
    try {
      const result = await call();
      emit("feedback", {
        kind: "ok",
        text: done(result),
        duplicate: result.duplicates.length
          ? t("app.badges.number_duplicate", { number, names: result.duplicates.join(", ") })
          : null,
      });
      emit("saved", result.badge_number);
    } catch (e) {
      emit("feedback", {
        kind: "error",
        text: errorMessage(e, t("common.error"), t("app.forbidden")),
        duplicate: null,
      });
    }
    return;
  }
  const result = await fb.run(key, call, done);
  if (!result) return;
  duplicates.value = result.duplicates;
  emit("saved", result.badge_number);
}
</script>
<template>
  <form
    class="form--inline badge-number"
    :class="{ 'badge-number--compact': compact }"
    data-testid="badge-number-form"
    @submit.prevent="save"
  >
    <label>
      {{ t("app.badges.number_label") }}
      <input
        v-model="value"
        name="badge_number"
        maxlength="20"
        autocomplete="off"
        inputmode="text"
        data-testid="badge-number-input"
      />
    </label>
    <button
      type="submit"
      class="button button--small"
      :class="{ 'button--icon': compact }"
      data-action="badge-number-save"
      :aria-label="compact ? t('app.badges.number_save') : undefined"
    >
      <Icon v-if="compact" name="check" :size="20" />
      <template v-else>{{ t("app.badges.number_save") }}</template>
    </button>
    <template v-if="!compact">
      <ActionFeedback :feedback="fb" :at="key" />
      <p
        v-if="duplicates.length"
        role="alert"
        class="flash flash--warning"
        data-testid="badge-number-duplicate"
      >
        {{ t("app.badges.number_duplicate", { number: value, names: duplicates.join(", ") }) }}
      </p>
    </template>
  </form>
</template>
