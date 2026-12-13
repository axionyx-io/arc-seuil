<script setup lang="ts">
import { ref } from "vue";
import { useI18n } from "vue-i18n";
// Saisie de l'adresse e-mail au kiosque (V2-3, Axionyx 02/12 : « il n'y a pas d'autocomplétion par rapport à l'adresse
// e-mail des gens qui viennent en tant que visiteurs »). Rien ne part pendant la frappe : ni requête, ni suggestion,
// ni liste ; la recherche part au seul bouton « Valider » (ou Entrée). Le navigateur ne propose rien non plus : type
// email, autocomplete, autocapitalize, autocorrect désactivés, correcteur coupé (Safari iPad ne montre pas l'adresse
// du visiteur précédent).
// label : clé du libellé (« Ou votre adresse e-mail » sous la caméra du QR).
const props = defineProps<{ id: string; busy?: boolean; label?: string }>();
const emit = defineEmits<{ (e: "submit", email: string): void }>();
const { t } = useI18n();
const email = ref("");
function submit() {
  const value = email.value.trim();
  if (!value || props.busy) return;
  emit("submit", value);
}
// Effacé par l'écran qui l'emploie (« Ce n'est pas moi », nouvel essai).
function clear() {
  email.value = "";
}
defineExpose({ clear });
</script>
<template>
  <form class="kiosk-email" novalidate data-testid="email-form" @submit.prevent="submit">
    <div class="field">
      <label :for="id">{{ t(label ?? "kiosk.email.label") }}</label>
      <input
        :id="id"
        v-model="email"
        type="email"
        inputmode="email"
        autocomplete="off"
        autocapitalize="off"
        autocorrect="off"
        spellcheck="false"
        maxlength="254"
      />
    </div>
    <button type="submit" class="kiosk-choice kiosk-choice--primary" :disabled="busy || !email.trim()">
      {{ t("kiosk.email.submit") }}
    </button>
  </form>
</template>
