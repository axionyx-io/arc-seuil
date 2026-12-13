<script setup lang="ts">
// Région défilante d'un tableau large (WCAG 2.1 AA, §7.5 ; audit de recette du 17/11, axe « scrollable-region-focusable ») :
// atteignable au clavier (tabindex 0 : les flèches font défiler), annoncée comme une région nommée par le titre du
// tableau. Seule façon d'écrire une région défilante dans le back-office (spec/system/scroll_regions_spec.rb).
defineProps<{ label: string }>();
</script>

<template>
  <div class="table-scroll" tabindex="0" role="region" :aria-label="label" data-scroll-region>
    <slot />
  </div>
</template>
