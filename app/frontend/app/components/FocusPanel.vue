<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref, useId } from "vue";
// Panneau ouvert sur place par une action (règlement, tâches au poste, code Wi-Fi) : dialogue NON modal (le reste de
// la page reste utilisable, donc pas d'aria-modal), nommé par son titre. À l'ouverture, le focus y entre (le panneau
// s'affiche au-dessus de la liste, loin du bouton qui l'a ouvert : sans cela, clavier et lecteur d'écran ne le
// trouvent pas, WCAG 2.4.3) ; Échap le ferme ; à la fermeture, le focus revient au bouton d'origine s'il existe
// encore, sinon au contenu principal (lot 3, B15).
// Variante MODALE (`modal`, import PDF du point 16, revue pi-M5) : aria-modal, et tout le reste de la page rendu
// `inert` pendant l'ouverture (ni focus, ni clic, ni lecture d'écran derrière : le Tab ne sort plus du dialogue) ; le
// panneau doit alors être téléporté sous <body>. `heading` choisit le niveau du titre (h3 par défaut).
const props = withDefaults(
  defineProps<{ title: string; testid?: string; modal?: boolean; heading?: 2 | 3 }>(),
  {
    testid: undefined,
    modal: false,
    heading: 3,
  },
);
const emit = defineEmits<{ (e: "cancel"): void }>();
const root = ref<HTMLElement | null>(null);
const titleId = useId();
let opener: HTMLElement | null = null;
let inerted: Element[] = [];
onMounted(() => {
  opener = document.activeElement instanceof HTMLElement ? document.activeElement : null;
  if (props.modal && root.value) {
    const host = root.value;
    inerted = Array.from(document.body.children).filter(
      (el) => !el.contains(host) && !el.hasAttribute("inert"),
    );
    inerted.forEach((el) => el.setAttribute("inert", ""));
  }
  root.value?.focus();
});
onBeforeUnmount(() => {
  inerted.forEach((el) => el.removeAttribute("inert")); // avant de rendre le focus : un élément inert ne le prend pas
  inerted = [];
  const target = opener?.isConnected ? opener : document.querySelector<HTMLElement>("main");
  if (
    target &&
    !target.hasAttribute("tabindex") &&
    !target.matches("a[href], button, input, select, textarea")
  ) {
    target.setAttribute("tabindex", "-1");
  }
  target?.focus();
});
// Piège de focus de la variante modale : après le dernier contrôle, Tab revient au premier (Maj+Tab, l'inverse) ; sans
// lui, le focus sortait vers <body> puis la barre du navigateur (keyboard_spec, 08/12).
const FOCUSABLE =
  'a[href], button:not([disabled]), input:not([disabled]):not([type="hidden"]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"]), [contenteditable="true"]';
function trap(event: KeyboardEvent) {
  if (!props.modal || event.key !== "Tab" || event.defaultPrevented || !root.value) return;
  const items = Array.from(root.value.querySelectorAll<HTMLElement>(FOCUSABLE)).filter(
    (el) => el.getClientRects().length > 0,
  );
  if (!items.length) return;
  const first = items[0]!;
  const last = items[items.length - 1]!;
  const active = document.activeElement;
  if (event.shiftKey && (active === first || active === root.value)) {
    event.preventDefault();
    last.focus();
  } else if (!event.shiftKey && active === last) {
    event.preventDefault();
    first.focus();
  }
}
function onKeydown(event: KeyboardEvent) {
  trap(event);
  if (event.key !== "Escape") return;
  event.stopPropagation();
  emit("cancel");
}
</script>
<template>
  <section
    ref="root"
    :class="props.modal ? null : 'panel'"
    role="dialog"
    :aria-modal="props.modal ? 'true' : undefined"
    :aria-labelledby="titleId"
    tabindex="-1"
    :data-testid="props.testid"
    @keydown="onKeydown"
  >
    <component :is="`h${props.heading}`" :id="titleId">{{ props.title }}</component>
    <slot />
  </section>
</template>
