<script setup lang="ts">
import { onBeforeUnmount, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, ApiError } from "@/lib/api";
import { useKioskStore } from "@/kiosk/stores/kiosk";
import KioskFrame from "@/kiosk/components/KioskFrame.vue";
import LoadFailed from "@/components/LoadFailed.vue";
// Recherche de l'hôte (KIO-04) : 3 lettres au moins, hôtes de l'entité disponibles sur ce site ; nom et
// service seulement (KIO-09).
interface HostHit {
  id: string;
  name: string;
  department?: string | null;
  // Au téléphone (KIO-14) : l'entité à la place du service.
  tenant?: string;
}
const { t } = useI18n();
const store = useKioskStore();
const query = ref("");
const hosts = ref<HostHit[]>([]);
const searched = ref(false);
// Recherche sans réponse (DISP-02, lot C du 28/11) : « Réponse non reçue », « Adressez-vous à l'accueil » et
// « Réessayer » (avant : le message seul, sans relance). Un 422 (saisie refusée) n'est pas un échec de lecture.
const failed = ref<unknown>(null);
let timer: ReturnType<typeof setTimeout> | undefined;
// Annulé au démontage (11/12, Axionyx 12h11) : aucune recherche ni aucun rendu après avoir quitté l'écran.
onBeforeUnmount(() => clearTimeout(timer));
function search() {
  store.touch();
  clearTimeout(timer);
  const q = query.value.trim();
  if (q.length < 3) {
    hosts.value = [];
    searched.value = false;
    return;
  }
  timer = setTimeout(async () => {
    try {
      // Le nom cherché part dans le corps (POST), jamais dans l'adresse ni les journaux d'accès
      // (comme /kiosk/expected et /kiosk/present depuis l'audit neutre du 26/11).
      const body = JSON.stringify({ tenant: store.tenant?.public_id ?? "", q, locale: store.locale });
      hosts.value = (await api<{ hosts: HostHit[] }>("/kiosk/hosts", { method: "POST", body })).hosts;
      failed.value = null;
    } catch (e) {
      hosts.value = [];
      failed.value = e instanceof ApiError && e.status === 422 ? null : e;
    }
    searched.value = true;
  }, 300);
}
function choose(host: HostHit) {
  store.chooseHost({ id: host.id, name: host.name });
  void store.advance();
}
</script>
<template>
  <KioskFrame :title="t('kiosk.host_title')" back @back="store.back()">
    <div class="field">
      <label for="host-query">{{ t("kiosk.host_search") }}</label>
      <input id="host-query" v-model="query" autocomplete="off" @input="search" />
    </div>
    <p v-if="store.errors.host" class="kiosk-error" role="alert">{{ store.errors.host }}</p>
    <LoadFailed v-if="failed" space="kiosk" :error="failed" :hint="t('kiosk.degraded')" @retry="search" />
    <ul class="kiosk-results" data-testid="host-results">
      <li v-for="host in hosts" :key="host.id">
        <button type="button" class="kiosk-choice" :disabled="store.submitting" @click="choose(host)">
          {{ host.name
          }}<span v-if="host.department || host.tenant" class="kiosk-muted">
            — {{ host.department ?? host.tenant }}</span
          >
        </button>
      </li>
    </ul>
    <p v-if="searched && !hosts.length && !failed" class="kiosk-hint">{{ t("kiosk.host_none") }}</p>
  </KioskFrame>
</template>
