<script setup lang="ts">
// Bandeau « Comparer » du Parcours (V2-14, verdict v8 de la maquette) : quand la coquille met les tablettes en plein
// écran, la ligne n'est plus visible ; ce bandeau compact dit, pour le visiteur suivi, le chemin publié et celui du
// brouillon étape par étape (ajoutée / retirée), et fait avancer les deux tablettes ensemble (◀ ▶ → écran montré).
// À placer par la coquille G3 au-dessus ou au-dessous des tablettes en plein écran (son emplacement n'existe pas
// encore) ; l'onglet le montre aussi en tête tant que la comparaison est active.
import { computed, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { pathFor, type JourneyDocument } from "@/lib/journey";
import { diffPaths, type Persona } from "./model";

const props = defineProps<{
  published: JourneyDocument | null;
  draft: JourneyDocument;
  persona: Persona;
  // Document publié en cours de recherche : ni message « non disponible », ni différence inventée.
  pending?: boolean;
}>();
const emit = defineEmits<{ show: [screen: string] }>();
const { t } = useI18n();

const draftPath = computed(() => pathFor(props.draft, props.persona));
const publishedPath = computed(() => (props.published ? pathFor(props.published, props.persona) : []));
// Sans document publié, aucune différence inventée : le chemin du brouillon seul, sans marque.
const rows = computed(() =>
  props.published
    ? diffPaths(publishedPath.value, draftPath.value)
    : draftPath.value.map((step) => ({ step, mark: "same" as const })),
);
// Écran montré : avance dans la suite commune (étapes des deux versions dans l'ordre).
const index = ref(0);
watch(rows, () => (index.value = Math.min(index.value, Math.max(rows.value.length - 1, 0))));
const current = computed(() => rows.value[index.value]);
function go(delta: -1 | 1) {
  const next = index.value + delta;
  if (next < 0 || next >= rows.value.length) return;
  index.value = next;
  emit("show", rows.value[next].step);
}
</script>

<template>
  <section
    class="journeys-compare"
    data-testid="journey-compare-strip"
    :aria-label="t('app.journeys.compare_label')"
  >
    <p v-if="!published && pending" class="journeys-compare__unavailable" aria-live="polite">
      {{ t("app.journeys.compare_loading") }}
    </p>
    <p v-else-if="!published" class="journeys-compare__unavailable" data-testid="journey-compare-unavailable">
      {{ t("app.journeys.compare_unavailable") }}
    </p>
    <ol class="journeys-compare__steps">
      <li
        v-for="(row, i) in rows"
        :key="`${row.step}-${i}`"
        class="journeys-compare__step"
        :class="[`journeys-compare__step--${row.mark}`, { 'journeys-compare__step--current': i === index }]"
        :data-mark="row.mark"
        :aria-current="i === index ? 'step' : undefined"
      >
        {{ t(`app.journeys.steps.${row.step}`) }}
        <span v-if="row.mark !== 'same'" class="journeys-compare__mark">{{
          t(`app.journeys.diff.${row.mark}`)
        }}</span>
      </li>
    </ol>
    <div class="journeys-compare__nav">
      <button
        type="button"
        class="button button--ghost journeys-button"
        data-testid="journey-compare-prev"
        :disabled="index === 0"
        :aria-label="t('app.journeys.screen_prev')"
        @click="go(-1)"
      >
        ◀
      </button>
      <span class="journeys-compare__pos">{{ current ? t(`app.journeys.steps.${current.step}`) : "" }}</span>
      <button
        type="button"
        class="button button--ghost journeys-button"
        data-testid="journey-compare-next"
        :disabled="index >= rows.length - 1"
        :aria-label="t('app.journeys.screen_next')"
        @click="go(1)"
      >
        ▶
      </button>
    </div>
  </section>
</template>
