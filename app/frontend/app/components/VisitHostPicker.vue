<script setup lang="ts">
import { onBeforeUnmount, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import type { HostRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Choix d'un hôte de l'entité dans l'annuaire (VIS-02), 3 lettres au moins : réservé à la réception.
const emit = defineEmits<{ (e: "pick", host: HostRow): void }>();
const props = defineProps<{ inputId: string }>();
const { t } = useI18n();
const query = ref("");
const hits = ref<HostRow[]>([]);
// Réponse perdue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une liste vide muette.
const failure = ref<unknown>(null);
let timer: ReturnType<typeof setTimeout> | undefined;
// Annulé au démontage (11/12, Axionyx 12h11) : aucune recherche ni aucun rendu après avoir quitté l'écran.
onBeforeUnmount(() => clearTimeout(timer));
function search() {
  clearTimeout(timer);
  timer = setTimeout(async () => {
    failure.value = null;
    if (query.value.trim().length < 3) return void (hits.value = []);
    try {
      hits.value = (
        await api<{ hosts: HostRow[] }>(`/app/hosts?q=${encodeURIComponent(query.value.trim())}`)
      ).hosts;
    } catch (e) {
      hits.value = [];
      failure.value = e;
    }
  }, 250);
}
function pick(host: HostRow) {
  emit("pick", host);
  hits.value = [];
  query.value = "";
}
</script>
<template>
  <div class="field">
    <label :for="props.inputId">{{ t("app.admin.host_choose") }}</label>
    <input :id="props.inputId" v-model="query" autocomplete="off" @input="search" />
  </div>
  <LoadFailed v-if="failure" :error="failure" @retry="search" />
  <ul class="choices">
    <li v-for="host in hits" :key="host.login">
      <button type="button" class="link" @click="pick(host)">{{ host.name }}</button>
    </li>
  </ul>
</template>
