<script setup lang="ts">
// Aperçu d'un SMS façon écran de téléphone (refonte visuelle 27/11, point 9 ; démonstration : SMS remis par e-mail) :
// destinataire masqué en tête, heure, bulle du message avec le texte complet, phrase de démonstration et précision
// éventuelle (relais, nombre de destinataires). Jetons de backoffice.css seulement (clair et sombre), feuille scoped
// (CSP : aucun style en ligne).
const props = defineProps<{
  number: string | null;
  time: string;
  body: string;
  note: string;
  detail?: string | null;
}>();
</script>
<template>
  <figure class="sms-phone" data-testid="sms-phone">
    <div class="sms-phone__screen">
      <p class="sms-phone__head">
        <span class="sms-phone__number">{{ props.number ?? "—" }}</span>
        <span class="sms-phone__time">{{ props.time }}</span>
      </p>
      <p class="sms-phone__bubble" data-testid="sms-bubble">{{ props.body }}</p>
    </div>
    <figcaption class="sms-phone__note">
      <span data-testid="sms-preview-note">{{ props.note }}</span>
      <span v-if="props.detail" class="sms-phone__detail">{{ props.detail }}</span>
    </figcaption>
  </figure>
</template>
<style scoped>
.sms-phone {
  margin: 0.5rem 0;
  max-width: 22rem;
}
.sms-phone__screen {
  border: 2px solid var(--border);
  border-radius: 1.5rem;
  background: var(--bg);
  padding: 1rem 0.875rem 1.25rem;
  box-shadow: var(--shadow);
}
.sms-phone__head {
  display: flex;
  justify-content: space-between;
  gap: 0.5rem;
  margin: 0 0 0.75rem;
  padding-bottom: 0.5rem;
  border-bottom: 1px solid var(--border);
  color: var(--muted);
  font-size: max(0.875rem, var(--fs-floor, 0.875rem));
}
.sms-phone__number {
  color: var(--title);
  font-weight: 700;
}
.sms-phone__bubble {
  margin: 0;
  max-width: 90%;
  padding: 0.625rem 0.75rem;
  border-radius: 1rem 1rem 1rem 0.25rem;
  background: var(--surface-2);
  color: var(--text);
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}
.sms-phone__note {
  display: flex;
  flex-direction: column;
  gap: 0.125rem;
  margin-top: 0.5rem;
  color: var(--muted);
  font-size: max(0.875rem, var(--fs-floor, 0.875rem));
}
</style>
