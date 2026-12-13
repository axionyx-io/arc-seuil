<script setup lang="ts">
import { computed, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { entityColor, onColor } from "@/lib/contrast";
import { languageName } from "@/lib/i18n";
import type { Translations } from "@/app/types";
// Aperçu en direct de l'accueil du kiosque (refonte visuelle 27/11, point 22 ; ADM-06, KIO-01) : bandeau aux couleurs
// choisies avec le texte que le kiosque y posera (blanc ou noir, lib/contrast.ts onColor, comme KioskFrame.vue), logo
// (ou le nom de l'entité en logo texte quand il n'y en a pas), image de fond, texte d'accueil dans chaque langue. Mis à
// jour à chaque changement, AVANT d'enregistrer ; rien n'est envoyé au serveur. Le parcours complet se prévisualise
// depuis « Kiosques » (ADM-08).
const props = defineProps<{
  tenantName: string;
  primary: string | null | undefined;
  welcome: Translations | null | undefined;
  locales: readonly string[];
  logoUrl?: string | null;
  backgroundUrl?: string | null;
  siteName?: string | null;
}>();
const { t } = useI18n();
const shown = ref(props.locales[0] ?? "fr");
watch(
  () => props.locales,
  (list) => {
    if (!list.includes(shown.value)) shown.value = list[0] ?? "fr";
  },
);
const color = computed(() => entityColor(props.primary));
const ink = computed(() => onColor(color.value));
const title = computed(
  () => props.welcome?.[shown.value] || props.welcome?.fr || t("kiosk.welcome", {}, { locale: shown.value }),
);
const frameStyle = computed(() =>
  props.backgroundUrl ? { backgroundImage: `url("${props.backgroundUrl}")` } : {},
);
const bandStyle = computed(() => ({ background: color.value, color: ink.value }));
</script>
<template>
  <figure class="kiosk-preview" data-testid="kiosk-preview">
    <figcaption class="kiosk-preview__caption">
      <strong>{{ t("app.admin.kiosk_preview.title") }}</strong>
      <span class="muted">{{ t("app.admin.kiosk_preview.hint") }}</span>
    </figcaption>
    <div class="kiosk-preview__locales" role="group" :aria-label="t('app.admin.kiosk_preview.locale')">
      <button
        v-for="locale in locales"
        :key="locale"
        type="button"
        class="button button--small"
        :class="{ 'button--ghost': locale !== shown }"
        :aria-pressed="locale === shown"
        :data-testid="`preview-locale-${locale}`"
        @click="shown = locale"
      >
        {{ languageName(locale) }}
      </button>
    </div>
    <div
      class="kiosk-preview__screen"
      :class="{ 'kiosk-preview__screen--background': backgroundUrl }"
      :style="frameStyle"
      :lang="shown"
    >
      <div class="kiosk-preview__band" :style="bandStyle" data-testid="preview-band">
        <img
          v-if="logoUrl"
          :src="logoUrl"
          :alt="t('kiosk.logo_alt', { name: tenantName })"
          class="kiosk-preview__logo"
          data-testid="preview-logo"
        />
        <p v-else class="kiosk-preview__wordmark" data-testid="preview-wordmark">{{ tenantName }}</p>
        <p class="kiosk-preview__title" data-testid="preview-welcome">{{ title }}</p>
        <p v-if="logoUrl" class="kiosk-preview__tenant">{{ tenantName }}</p>
      </div>
      <div class="kiosk-preview__choices" aria-hidden="true">
        <span class="kiosk-preview__choice">{{ t("kiosk.announced", {}, { locale: shown }) }}</span>
        <span class="kiosk-preview__choice">{{ t("kiosk.unannounced", {}, { locale: shown }) }}</span>
        <span class="kiosk-preview__choice">{{ t("kiosk.leaving", {}, { locale: shown }) }}</span>
      </div>
      <p v-if="siteName" class="kiosk-preview__site">{{ siteName }}</p>
    </div>
  </figure>
</template>
<style scoped>
.kiosk-preview {
  margin: 0 0 16px;
  display: grid;
  gap: 8px;
  max-width: 420px;
}
.kiosk-preview__caption {
  display: grid;
  gap: 2px;
}
.kiosk-preview__locales {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
.kiosk-preview__screen {
  border: 1px solid var(--border);
  border-radius: 16px;
  overflow: hidden;
  background: var(--surface);
  display: grid;
  grid-template-rows: auto 1fr auto;
}
.kiosk-preview__screen--background {
  background-size: cover;
  background-position: center;
}
.kiosk-preview__band {
  text-align: center;
  padding: 14px 16px 18px;
  display: grid;
  justify-items: center;
  gap: 4px;
}
.kiosk-preview__logo {
  max-height: 40px;
  max-width: 60%;
}
.kiosk-preview__wordmark {
  margin: 0;
  font-family: var(--font-title, inherit);
  font-weight: 700;
  font-size: 1.15rem;
  letter-spacing: 0.06em;
}
.kiosk-preview__title {
  margin: 0;
  font-family: var(--font-title, inherit);
  font-weight: 700;
  font-size: 1.25rem;
  overflow-wrap: anywhere;
}
.kiosk-preview__tenant {
  margin: 0;
  font-size: 0.85rem;
  opacity: 0.92;
}
.kiosk-preview__choices {
  display: grid;
  gap: 8px;
  padding: 12px 24px;
  align-content: center;
}
.kiosk-preview__choice {
  border: 1px solid var(--border);
  border-radius: 12px;
  background: var(--surface);
  color: var(--text);
  padding: 8px 12px;
  text-align: center;
  font-size: 0.9rem;
}
.kiosk-preview__site {
  margin: 0;
  padding: 6px;
  text-align: center;
  font-size: 0.8rem;
  color: var(--muted);
  background: var(--surface);
}
</style>
