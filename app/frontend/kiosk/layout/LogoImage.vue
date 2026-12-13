<script setup lang="ts">
// Logo d'un bloc « logo » (V2-17 F, DECISIONS Axionyx 03/12 04h17) : parmi le logo et le second logo de la fiche, celui
// qui contraste le mieux avec le fond RÉEL de sa zone (mesuré sur le rendu, recalculé si le thème clair/sombre change).
// Tant que le choix n'est pas fait (deux fichiers), le logo reste invisible : jamais d'éclair de l'autre logo. Le rapport
// obtenu est signalé au jumeau du Studio (événement « seuil:logo-contrast », relayé par le pont de conception), qui
// avertit sous 3:1 ; la tablette ne refuse jamais rien.
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from "vue";
import { backgroundLuminance, imageLuminance, pickLogo } from "@/kiosk/layout/logo_contrast";

// « context » : ce qui change le fond de la zone sans changer les fichiers (gabarit, zone, couleur de marque) ; le choix
// est refait à chaque changement, sans rechargement (geste F a68c09ef, F-1 : Centré → Empilé gardait le logo foncé sur
// le bandeau foncé).
const props = defineProps<{ logo?: string | null; logoAlt?: string | null; alt: string; context?: string }>();
const img = ref<HTMLImageElement | null>(null);
const sources = computed(() => [props.logo, props.logoAlt].filter((s): s is string => !!s));
const src = ref<string | null>(sources.value[0] ?? null);
const contrast = ref<number | null>(null);
const pending = ref(sources.value.length > 1);
let sequence = 0;

async function choose() {
  const run = ++sequence;
  const list = sources.value;
  if (!list.length) return;
  const luminances = await Promise.all(list.map((source) => imageLuminance(source)));
  await nextTick();
  if (run !== sequence) return;
  const best = pickLogo(
    list.map((source, i) => ({ src: source, luminance: luminances[i] ?? null })),
    backgroundLuminance(img.value?.parentElement ?? null),
  );
  src.value = best?.src ?? list[0]!;
  contrast.value = best?.ratio ?? null;
  pending.value = false;
  window.dispatchEvent(new CustomEvent("seuil:logo-contrast", { detail: { ratio: contrast.value } }));
}

const scheme = window.matchMedia?.("(prefers-color-scheme: dark)");
const onScheme = () => void choose();
onMounted(() => {
  void choose();
  scheme?.addEventListener?.("change", onScheme);
});
onBeforeUnmount(() => scheme?.removeEventListener?.("change", onScheme));
watch(
  () => props.context,
  () => void nextTick(() => void choose()),
);
watch(sources, (list) => {
  src.value = list[0] ?? null;
  pending.value = list.length > 1;
  void choose();
});
</script>

<template>
  <img
    v-if="src"
    ref="img"
    :src="src"
    :alt="alt"
    class="kiosk-logo"
    :class="{ 'kiosk-logo--pending': pending }"
    :data-logo-variant="src === logo ? 'main' : 'alt'"
    :data-logo-contrast="contrast === null ? undefined : contrast.toFixed(1)"
    data-testid="logo"
  />
</template>
