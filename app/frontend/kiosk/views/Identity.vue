<script setup lang="ts">
import FieldsScreen from "@/kiosk/views/FieldsScreen.vue";
// Identité du visiteur sans rendez-vous (KIO-04) : champs standard réglés par l'administrateur (ADM-05).
</script>
<template>
  <FieldsScreen :standard="true" />
</template>
