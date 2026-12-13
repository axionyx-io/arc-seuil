<script setup lang="ts">
import { computed } from "vue";
import { useI18n } from "vue-i18n";
// Pagination d'une liste du back-office (VIS-10 carnet, visites, journal ; audit de recette du 17/11 :
// « 20 fiches sans pagination visible ») : AU-DESSUS du tableau, la plage affichée (et le total quand le serveur le
// donne), le numéro de page et deux vrais boutons. Seule façon d'écrire une pagination dans le back-office.
const props = defineProps<{
  page: number;
  more: boolean;
  count: number;
  perPage: number;
  total?: number | null;
}>();
const emit = defineEmits<{ (e: "update:page", value: number): void }>();
const { t } = useI18n();
const from = computed(() => (props.count ? (props.page - 1) * props.perPage + 1 : 0));
const to = computed(() => (props.page - 1) * props.perPage + props.count);
</script>

<template>
  <nav
    v-if="page > 1 || more || (total ?? 0) > 0"
    class="pager"
    :aria-label="t('app.pager.label')"
    data-testid="pager"
  >
    <p class="pager__range" aria-live="polite">
      {{
        total != null ? t("app.pager.range_total", { from, to, total }) : t("app.pager.range", { from, to })
      }}
    </p>
    <button v-if="page > 1" type="button" class="button button--small" @click="emit('update:page', page - 1)">
      {{ t("app.visits.previous") }}
    </button>
    <span class="pager__page">{{ t("app.pager.page", { page }) }}</span>
    <button v-if="more" type="button" class="button button--small" @click="emit('update:page', page + 1)">
      {{ t("app.visits.next") }}
    </button>
  </nav>
</template>
