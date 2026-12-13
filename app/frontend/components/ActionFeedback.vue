<script setup lang="ts">
// Message d'une action à côté de son bouton (lib/action_feedback.ts). La zone role="status" est
// toujours là (une zone vivante créée avec son texte n'est pas toujours annoncée) ; l'échec est une alerte.
import { computed } from "vue";
import Icon from "@/components/Icon.vue";
import type { ActionFeedbackApi } from "@/lib/action_feedback";

// errorId : id de l'alerte, pour qu'un champ la désigne (aria-describedby) quand l'échec le concerne.
const props = defineProps<{ feedback: ActionFeedbackApi; at: string; errorId?: string }>();
const mine = computed(() => props.feedback.state.key === props.at);
const ok = computed(() => mine.value && props.feedback.state.kind === "ok");
const failed = computed(() => mine.value && props.feedback.state.kind === "error");
</script>
<template>
  <span class="action-feedback-slot">
    <span
      role="status"
      class="action-feedback action-feedback--ok"
      :hidden="!ok"
      data-testid="action-feedback"
      ><template v-if="ok"><Icon name="check" :size="16" />{{ feedback.state.text }}</template></span
    >
    <span
      v-if="failed"
      :id="errorId"
      role="alert"
      class="action-feedback action-feedback--error"
      data-testid="action-feedback-error"
      ><Icon name="alert" :size="16" />{{ feedback.state.text }}</span
    >
  </span>
</template>
