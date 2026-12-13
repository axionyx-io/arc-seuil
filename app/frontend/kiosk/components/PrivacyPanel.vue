<script setup lang="ts">
import { nextTick, onBeforeUnmount, ref, useId } from "vue";
import { useI18n } from "vue-i18n";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import { usePrivacyHtml, usePrivacyText } from "@/kiosk/lib/privacy";
// Information du visiteur PRÉ-ANNONCÉ (RGPD-03, contrôle qualité du 28/11) : il ne passe ni par l'identité ni par le
// formulaire, où le sans-rendez-vous lit le texte de confidentialité. Sur le récapitulatif : une mention courte et un
// bouton « Confidentialité » qui ouvre le texte de l'entité de la visite en PANNEAU, sans écran de plus (règle des
// 4 écrans). Panneau superposé (dialogue modal) : le focus y entre, Tab y reste, Échap ou « Fermer » le referme et le
// focus revient au bouton ; le texte long défile dans sa zone, au doigt comme au clavier. Le récapitulatif suspend son
// retour automatique pendant la lecture (événements open/close).
const emit = defineEmits<{ (e: "open"): void; (e: "close"): void }>();
const { t } = useI18n();
const store = useKioskStore();
onBeforeUnmount(() => {
  if (open.value) store.panelClosed(); // démonté ouvert (retour d'inactivité) : le repos n'est jamais bloqué à vie
});
const text = usePrivacyText();
const html = usePrivacyHtml(); // HTML de notre rendu serveur assaini (V2 point 15)
const open = ref(false);
const opener = ref<HTMLButtonElement | null>(null);
const panel = ref<HTMLElement | null>(null);
const titleId = useId();
const panelId = useId();

async function show() {
  open.value = true;
  store.panelOpened();
  store.touch();
  emit("open");
  await nextTick();
  panel.value?.focus();
}
async function close() {
  if (!open.value) return;
  open.value = false;
  store.panelClosed();
  store.touch();
  emit("close");
  await nextTick();
  opener.value?.focus();
}
function onKeydown(event: KeyboardEvent) {
  if (event.key === "Escape") {
    event.stopPropagation();
    void close();
    return;
  }
  if (event.key !== "Tab" || !panel.value) return;
  // Tab reste dans le panneau (le récapitulatif est masqué derrière lui).
  const focusables = Array.from(panel.value.querySelectorAll<HTMLElement>("button, [tabindex='0']"));
  if (focusables.length === 0) return;
  const first = focusables[0];
  const last = focusables[focusables.length - 1];
  const active = document.activeElement;
  if (event.shiftKey && (active === first || active === panel.value)) {
    event.preventDefault();
    last.focus();
  } else if (!event.shiftKey && active === last) {
    event.preventDefault();
    first.focus();
  }
}
</script>
<template>
  <section class="kiosk-privacy kiosk-privacy--summary" data-testid="privacy-summary">
    <p class="kiosk-privacy__mention" data-testid="privacy-mention">
      {{ t("kiosk.privacy_mention", { tenant: store.tenant?.name ?? "" }) }}
    </p>
    <button
      ref="opener"
      type="button"
      class="kiosk-choice kiosk-privacy__open"
      aria-haspopup="dialog"
      :aria-expanded="open"
      :aria-controls="panelId"
      data-testid="privacy-open"
      @click="show"
    >
      {{ t("kiosk.privacy_open") }}
    </button>
    <div v-if="open" class="kiosk-privacy__backdrop" data-testid="privacy-backdrop" @click.self="close">
      <section
        :id="panelId"
        ref="panel"
        class="kiosk-privacy__panel"
        role="dialog"
        aria-modal="true"
        :aria-labelledby="titleId"
        tabindex="-1"
        data-testid="privacy-panel"
        @keydown="onKeydown"
        @scroll.capture="store.touch()"
      >
        <h2 :id="titleId">{{ t("kiosk.privacy_title", { tenant: store.tenant?.name ?? "" }) }}</h2>
        <!-- Zone qui défile (texte long) : atteignable au clavier, flèches pour la faire défiler. Texte de l'entité : HTML de
             RichText::HtmlRenderer (serveur, assaini), jamais un texte saisi ; texte par défaut : comme texte. -->
        <!-- eslint-disable vue/no-v-html -->
        <div
          v-if="html"
          class="kiosk-privacy__scroll kiosk-rich"
          tabindex="0"
          role="region"
          :aria-labelledby="titleId"
          data-testid="privacy-panel-text"
          v-html="html"
        />
        <!-- eslint-enable vue/no-v-html -->
        <div
          v-else
          class="kiosk-privacy__scroll"
          tabindex="0"
          role="region"
          :aria-labelledby="titleId"
          data-testid="privacy-panel-text"
        >
          {{ text }}
        </div>
        <button
          type="button"
          class="kiosk-choice kiosk-choice--primary"
          data-testid="privacy-close"
          @click="close"
        >
          {{ t("kiosk.privacy_close") }}
        </button>
      </section>
    </div>
  </section>
</template>
