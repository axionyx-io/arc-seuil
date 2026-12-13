<script setup lang="ts">
import { useI18n } from "vue-i18n";
// Adresse du back-office qui ne mène à aucun écran (#/nexiste-pas, lien recopié de travers) : un message et le chemin
// du retour au lieu d'une zone principale vide (refonte visuelle 27/11, point 21, constat du robot zéro plantage).
const { t } = useI18n();
</script>
<template>
  <section class="panel" data-testid="not-found">
    <h1>{{ t("app.not_found.title") }}</h1>
    <p>{{ t("app.not_found.text") }}</p>
    <p>
      <RouterLink to="/" class="button">{{ t("app.not_found.home") }}</RouterLink>
    </p>
  </section>
</template>
