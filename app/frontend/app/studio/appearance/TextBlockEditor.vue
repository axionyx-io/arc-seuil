<script setup lang="ts">
// Bloc « Texte » de l'accueil en texte riche (V2-17, point 15 « tous les textes », partage Axionyx 08/12 06h47) :
// champ riche par langue, profil « layout » (gras, italique, souligné, couleur, liens ; ni taille, ni police, ni
// alignement : ceux-là restent aux props du bloc), contexte layout_text (nom de l'entité, nom du site).
// Chaque saisie est rendue par le serveur comme sur la tablette (POST /app/admin/rich_text/preview, kiosk: true : liens
// rendus en texte, adresse entre parenthèses) et remontée à l'onglet, qui la pousse au jumeau (appearance.html).
import { onBeforeUnmount, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import { SUPPORTED_LOCALES } from "@/lib/i18n";
import RichTranslationsField from "@/app/components/rich_text/RichTranslationsField.vue";
import { isBlank, richTextSchema, type RichDoc } from "@/lib/rich_text/schema";
import { AA, formatRatio } from "@/lib/contrast";

type Docs = Record<string, RichDoc | null>;
const props = defineProps<{
  block: string;
  modelValue: Docs;
  // Mesures de la tablette simulée : fond réel de la zone du bloc, couleur la moins lisible.
  ground?: string | null;
  low?: { ratio: number; sample: string } | null;
}>();
// Plafond du profil « layout » (280) : compteur sous l'éditeur, caractère de trop refusé à la frappe.
const MAX_CHARS = richTextSchema.profiles.layout.text_chars;
const emit = defineEmits<{
  (e: "update:modelValue", value: Docs): void;
  (e: "html", value: Partial<Record<string, string>>): void;
}>();
const { t, locale } = useI18n();
const locales = SUPPORTED_LOCALES;
const failure = ref(false);

let seq = 0;
let timer: number | undefined;
// Annulé au démontage (11/12, Axionyx 12h11) : aucune recherche ni aucun rendu après avoir quitté l'écran.
onBeforeUnmount(() => window.clearTimeout(timer));
// HTML kiosque de chaque langue saisie (les autres retombent sur le français, puis sur le texte brut, à la tablette).
async function render(docs: Docs) {
  const mine = ++seq;
  const html: Partial<Record<string, string>> = {};
  try {
    await Promise.all(
      locales.map(async (locale) => {
        const doc = docs[locale];
        if (isBlank(doc)) return;
        const rendered = await api<{ html: string }>("/app/admin/rich_text/preview", {
          method: "POST",
          body: JSON.stringify({ profile: "layout", context: "layout_text", doc, kiosk: true }),
        });
        html[locale] = rendered.html;
      }),
    );
    failure.value = false;
  } catch {
    failure.value = true; // document refusé par le serveur : l'enregistrement le dira aussi
    return;
  }
  if (mine === seq) emit("html", html);
}
function schedule(docs: Docs) {
  window.clearTimeout(timer);
  timer = window.setTimeout(() => void render(docs), 250);
}
watch(
  () => props.block,
  () => void render(props.modelValue),
  { immediate: true },
);
function change(value: Docs) {
  emit("update:modelValue", value);
  schedule(value);
}
</script>

<template>
  <div class="studio-appearance__text" data-testid="appearance-text-block">
    <RichTranslationsField
      :model-value="modelValue"
      :name="`layout_text_${block}`"
      :label="t('app.studio.appearance.text_block.label')"
      :locales="locales"
      profile="layout"
      context="layout_text"
      :importable="false"
      :max-chars="MAX_CHARS"
      :ground="ground ?? null"
      @update:model-value="change"
    />
    <p class="studio-texts__where">{{ t("app.studio.appearance.text_block.hint") }}</p>
    <p
      v-if="low && low.ratio < AA"
      class="notice-info studio-notice--warn"
      role="status"
      data-testid="text-block-contrast"
    >
      {{
        t(
          low.ratio < 3
            ? "app.studio.appearance.text_block.illegible"
            : "app.studio.appearance.text_block.low_contrast",
          {
            sample: low.sample,
            ratio: formatRatio(low.ratio, locale),
            minimum: formatRatio(AA, locale),
          },
        )
      }}
    </p>
    <p v-if="failure" class="notice-info studio-notice--alert" role="alert">
      {{ t("app.studio.appearance.text_block.refused") }}
    </p>
  </div>
</template>
