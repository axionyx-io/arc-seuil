<script setup lang="ts">
// Champ fichier dans la langue de l'interface : le contrôle natif
// affichait « Choose File / No file chosen » sur un poste en anglais. Le champ natif reste le seul élément focalisable
// (clavier : Tab puis Entrée ou Espace ouvre le choix ; lecteur d'écran : libellé de l'écran par son <label for>), masqué
// visuellement ; un bouton peint dans la langue de l'interface et le nom du fichier choisi l'accompagnent. Les attributs
// (id, accept, capture, name, disabled) et l'écouteur @change de l'écran vont au champ natif, inchangés ; le nom est lu
// en phase de capture, avant l'écouteur de l'écran (qui peut vider le champ après lecture, PolicyEdit).
import { ref } from "vue";
import { useI18n } from "vue-i18n";

defineOptions({ inheritAttrs: false });
// Message d'erreur de l'écran pour ce champ (relecture2 08/12 19h17 et 21h46 : le lecteur d'écran ne disait que le nom
// du fichier) : lu d'abord, puis le nom du fichier choisi.
const props = defineProps<{ describedBy?: string }>();
const { t } = useI18n();
const input = ref<HTMLInputElement | null>(null);
const chosen = ref("");
const nameId = `file-input-name-${Math.random().toString(36).slice(2, 10)}`;

function update(event: Event) {
  const files = (event.target as HTMLInputElement).files;
  chosen.value = files && files.length > 0 ? Array.from(files, (file) => file.name).join(", ") : "";
}
function open() {
  input.value?.click();
}
// Remise à zéro par l'écran (formulaire envoyé) : champ et nom affiché.
function clear() {
  if (input.value) input.value.value = "";
  chosen.value = "";
}
defineExpose({ clear, input });
</script>
<template>
  <span class="file-input">
    <input
      ref="input"
      class="file-input__native"
      type="file"
      v-bind="$attrs"
      :aria-describedby="props.describedBy ? `${props.describedBy} ${nameId}` : nameId"
      @change.capture="update"
    />
    <span class="button button--ghost button--small file-input__button" aria-hidden="true" @click="open">{{
      t("common.file_input.choose")
    }}</span>
    <span :id="nameId" class="file-input__name" data-testid="file-input-name">{{
      chosen || t("common.file_input.none")
    }}</span>
  </span>
</template>
