<script setup lang="ts">
import { computed, useId } from "vue";
import { useI18n } from "vue-i18n";
import { useSessionStore } from "@/app/stores/session";
import Icon from "@/components/Icon.vue";
import { setFirstStepsVisible } from "@/lib/firstSteps";
// Premier usage guidé (ADR-0027, étape 3) : repères de la coque pour tous (menu, aide « ? », thème), puis les tâches
// que le rôle permet, chacune avec un lien vers son écran ; masquable, et rouvert depuis le menu du compte.
const { t } = useI18n();
const session = useSessionStore();
const titleId = useId();
const can = (...permissions: string[]) => permissions.some((p) => session.can(p));
const steps = computed(() =>
  [
    { key: "nav", show: true },
    { key: "help", show: true },
    {
      key: "visit",
      to: "/visits/new",
      label: "app.visits.new",
      show: can("visits.create_any", "visits.create_own"),
    },
    {
      key: "registry",
      to: "/registry",
      label: "app.registry.title",
      show: can("visits.read_all", "registry.read_site"),
    },
    { key: "emergency", to: "/emergency", label: "app.emergency.title", show: can("evacuation.manage") },
    { key: "settings", to: "/admin/sites", label: "app.admin.sites", show: can("settings.manage") },
    { key: "roles", to: "/admin/roles", label: "app.roles.title", show: can("roles.manage") },
    { key: "theme", show: true },
  ].filter((step) => step.show),
);
</script>
<template>
  <section class="panel first-steps" data-testid="first-steps" :aria-labelledby="titleId">
    <h2 :id="titleId">{{ t("app.first_steps.title") }}</h2>
    <p class="muted">{{ t("app.first_steps.intro") }}</p>
    <ol class="first-steps__list">
      <li v-for="step in steps" :key="step.key" :data-step="step.key">
        <span>{{ t(`app.first_steps.${step.key}`) }}</span>
        <RouterLink
          v-if="step.to"
          :to="step.to"
          class="button button--small button--ghost"
          :aria-label="`${t('app.first_steps.open')} — ${t(step.label ?? '')}`"
          >{{ t("app.first_steps.open") }}</RouterLink
        >
      </li>
    </ol>
    <button
      type="button"
      class="button button--small"
      data-action="dismiss"
      @click="setFirstStepsVisible(false)"
    >
      <Icon name="check" :size="18" />{{ t("app.first_steps.dismiss") }}
    </button>
  </section>
</template>
