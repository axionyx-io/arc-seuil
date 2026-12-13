<script setup lang="ts">
import { reactive } from "vue";
import { useI18n } from "vue-i18n";
import type { ReturningCard } from "@/kiosk/types";
// Fiche du contact au « Je suis déjà venu·e » (point 2 de la fiche V2, à la place de « C'est bien vous ? ») : civilité,
// prénom, nom, entreprise, fonction en clair et modifiables ; e-mail et téléphone jamais affichés, seulement l'indication
// masquée du serveur, champ vide à ressaisir pour les changer. La borne n'écrit jamais la fiche : les corrections partent
// avec la visite et sont vérifiées par l'accueil (phrase à l'écran). « Ce n'est pas moi » : retour à l'accueil, rien
// d'envoyé.
const props = defineProps<{ card: ReturningCard; busy?: boolean }>();
const emit = defineEmits<{ (e: "confirm", values: Record<string, string>): void; (e: "notMe"): void }>();
const { t } = useI18n();
const values = reactive<Record<string, string>>(
  Object.fromEntries(props.card.fields.map((f) => [f.key, f.value ?? ""])),
);
const masked = (key: string) => props.card.fields.find((f) => f.key === key)?.hint !== undefined;
function confirm() {
  // Champ masqué laissé vide : rien d'envoyé (la fiche garde le sien) ; les autres partent tels quels.
  emit(
    "confirm",
    Object.fromEntries(
      Object.entries(values)
        .map(([key, value]) => [key, value.trim()])
        .filter(([key, value]) => !(masked(key) && value === "")),
    ),
  );
}
</script>
<template>
  <!-- Au focus, le bloc entier du champ (libellé, champ, aide) entre le haut de la carte et le pied (data-reveal-foot) :
       lib/reveal_field, branché sur KioskFrame. -->
  <form class="kiosk-form" data-testid="returning-card" @submit.prevent="confirm">
    <p class="kiosk-hint">{{ t("kiosk.returning_card.hint") }}</p>
    <div v-for="field in card.fields" :key="field.key" class="field kiosk-field" :data-field="field.key">
      <label :for="`card-${field.key}`">{{ field.label }}</label>
      <select
        v-if="field.key === 'salutation'"
        :id="`card-${field.key}`"
        v-model="values[field.key]"
        :name="field.key"
      >
        <option value="">{{ t("kiosk.returning_card.none") }}</option>
        <option value="ms">{{ t("kiosk.salutations.ms") }}</option>
        <option value="mr">{{ t("kiosk.salutations.mr") }}</option>
      </select>
      <template v-else>
        <input
          :id="`card-${field.key}`"
          v-model="values[field.key]"
          :name="field.key"
          :type="field.key === 'email' ? 'email' : field.key === 'phone' ? 'tel' : 'text'"
          :inputmode="field.key === 'phone' ? 'tel' : undefined"
          autocomplete="off"
          :aria-describedby="field.hint ? `card-${field.key}-hint` : undefined"
        />
        <p
          v-if="field.hint"
          :id="`card-${field.key}-hint`"
          class="kiosk-hint"
          :data-testid="`card-hint-${field.key}`"
        >
          {{ t("kiosk.returning_card.masked", { hint: field.hint }) }}
        </p>
      </template>
    </div>
    <p class="kiosk-hint" data-testid="returning-card-review">{{ t("kiosk.returning_card.review") }}</p>
    <!-- Pied de carte toujours visible (réel de la revue de code, iPad portrait 820 × 1180 : « Ce n'est pas moi » sous le bas de la
         carte) : les champs défilent au-dessus si la fiche est longue, les deux réponses restent à l'écran. -->
    <div class="kiosk-card-actions" data-reveal-foot data-testid="returning-card-actions">
      <button type="submit" class="kiosk-choice kiosk-choice--primary" :disabled="busy">
        {{ t("kiosk.returning_card.continue") }}
      </button>
      <button
        type="button"
        class="kiosk-choice"
        data-testid="returning-card-not-me"
        :disabled="busy"
        @click="emit('notMe')"
      >
        {{ t("kiosk.returning_card.not_me") }}
      </button>
    </div>
  </form>
</template>
