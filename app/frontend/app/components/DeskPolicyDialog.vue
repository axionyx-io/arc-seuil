<script setup lang="ts">
import { ref } from "vue";
import { useI18n } from "vue-i18n";
import SignaturePad from "@/kiosk/components/SignaturePad.vue";
import FocusPanel from "@/app/components/FocusPanel.vue";
import type { DeskPolicy } from "@/app/types";
// Règlement non signé au poste d'accueil (REC-04, Q-L2-3) : la réception tend sa tablette au visiteur qui signe au
// doigt, ou coche « règlement remis sur papier » (journalisé, sans image). Texte assaini par le serveur.
const props = defineProps<{ policies: DeskPolicy[] }>();
const emit = defineEmits<{
  (e: "submit", value: { signature: string | null; paper: boolean }): void;
  (e: "cancel"): void;
}>();
const { t } = useI18n();
const signature = ref<string | null>(null);
const paper = ref(false);
</script>
<template>
  <FocusPanel :title="t('app.desk.policy_title')" testid="desk-policy" @cancel="emit('cancel')">
    <p class="muted">{{ t("app.desk.policy_intro") }}</p>
    <article v-for="policy in props.policies" :key="policy.id" class="policy">
      <h4>{{ policy.title }}</h4>
      <!-- eslint-disable-next-line vue/no-v-html -->
      <div v-html="policy.html" />
    </article>
    <SignaturePad v-if="!paper" @change="signature = $event" />
    <label class="check">
      <input v-model="paper" type="checkbox" name="paper_policy" />
      {{ t("app.desk.paper") }}
    </label>
    <div class="actions">
      <button
        type="button"
        class="button"
        :disabled="!paper && !signature"
        @click="emit('submit', { signature: paper ? null : signature, paper })"
      >
        {{ t("app.desk.confirm_arrival") }}
      </button>
      <button type="button" class="link" @click="emit('cancel')">{{ t("app.desk.cancel") }}</button>
    </div>
  </FocusPanel>
</template>
