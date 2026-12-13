<script setup lang="ts">
import { useI18n } from "vue-i18n";
// « Est-ce bien vous ? » / « Qui êtes-vous ? » (décision d'Axionyx de 22h00, (2) et (3)) : avant toute confirmation, la
// borne ne montre que le prénom et l'initiale du nom (« Marie C. ») ; une adresse partagée par plusieurs personnes donne
// la liste de leurs étiquettes. Rien d'autre (ni hôte, ni entreprise, ni salutation) avant le toucher.
export interface Candidate {
  ref: string;
  label: string;
}
// confirmLabel : texte du bouton de la personne seule (« C'est bien moi » ; au départ « Confirmer mon départ »).
withDefaults(defineProps<{ candidates: Candidate[]; busy?: boolean; confirmLabel?: string }>(), {
  confirmLabel: "kiosk.email.its_me",
});
const emit = defineEmits<{ (e: "choose", ref: string): void; (e: "notMe"): void }>();
const { t } = useI18n();
</script>
<template>
  <div class="kiosk-results" data-testid="identity-confirm">
    <template v-if="candidates.length === 1">
      <p class="kiosk-lead" data-testid="identity-label">
        {{ t("kiosk.email.is_it_you", { name: candidates[0].label }) }}
      </p>
      <button
        type="button"
        class="kiosk-choice kiosk-choice--primary"
        :disabled="busy"
        @click="emit('choose', candidates[0].ref)"
      >
        {{ t(confirmLabel) }}
      </button>
    </template>
    <template v-else>
      <p class="kiosk-lead">{{ t("kiosk.email.who_are_you") }}</p>
      <button
        v-for="candidate in candidates"
        :key="candidate.ref"
        type="button"
        class="kiosk-choice"
        data-testid="identity-candidate"
        :disabled="busy"
        @click="emit('choose', candidate.ref)"
      >
        {{ candidate.label }}
      </button>
    </template>
    <button type="button" class="kiosk-choice" :disabled="busy" @click="emit('notMe')">
      {{ t(candidates.length === 1 ? "kiosk.departure_not_me" : "kiosk.email.none_of_them") }}
    </button>
  </div>
</template>
