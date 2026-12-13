<script setup lang="ts">
import { ref } from "vue";
import { useI18n } from "vue-i18n";
import { usePrivacyHtml, usePrivacyText } from "@/kiosk/lib/privacy";
// Information du visiteur (RGPD-03) sur les écrans où il saisit ses données : texte de confidentialité de l'entité
// visitée, dans sa langue ; texte par défaut si l'entité n'en a pas rédigé. Texte de l'entité : HTML de notre rendu serveur
// assaini (V2 point 15) ; texte par défaut : affiché comme texte.
const { t } = useI18n();
const open = ref(false);
const text = usePrivacyText();
const html = usePrivacyHtml();
</script>
<template>
  <section class="kiosk-privacy" data-testid="privacy-notice">
    <button
      type="button"
      class="kiosk-privacy__toggle"
      :aria-expanded="open"
      aria-controls="kiosk-privacy-text"
      @click="open = !open"
    >
      {{ t("kiosk.privacy_button") }}
    </button>
    <template v-if="open">
      <!-- HTML de RichText::HtmlRenderer (serveur, assaini), jamais un texte saisi -->
      <!-- eslint-disable vue/no-v-html -->
      <div
        v-if="html"
        id="kiosk-privacy-text"
        class="kiosk-privacy__text kiosk-rich"
        data-testid="privacy-text"
        v-html="html"
      />
      <!-- eslint-enable vue/no-v-html -->
      <p v-else id="kiosk-privacy-text" class="kiosk-privacy__text" data-testid="privacy-text">
        {{ text }}
      </p>
    </template>
  </section>
</template>
