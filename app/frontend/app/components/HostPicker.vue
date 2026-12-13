<script setup lang="ts">
import { onBeforeUnmount, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import type { HostRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Choix d'hôtes de l'entité dans l'annuaire (≥ 3 caractères, ADM-03) ; jamais d'e-mail affiché.
const props = defineProps<{ modelValue: HostRow[] }>();
const emit = defineEmits<{ (e: "update:modelValue", value: HostRow[]): void }>();
const { t } = useI18n();
const query = ref("");
const results = ref<HostRow[]>([]);
// Réponse perdue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une liste vide muette.
const failure = ref<unknown>(null);
let timer: ReturnType<typeof setTimeout> | undefined;
// Annulé au démontage (11/12, Axionyx 12h11) : aucune recherche ni aucun rendu après avoir quitté l'écran.
onBeforeUnmount(() => clearTimeout(timer));
function search() {
  clearTimeout(timer);
  const q = query.value.trim();
  failure.value = null;
  if (q.length < 3) {
    results.value = [];
    return;
  }
  timer = setTimeout(async () => {
    try {
      results.value = (await api<{ hosts: HostRow[] }>(`/app/admin/hosts?q=${encodeURIComponent(q)}`)).hosts;
    } catch (e) {
      results.value = [];
      failure.value = e;
    }
  }, 250);
}
function add(host: HostRow) {
  if (!props.modelValue.some((h) => h.login === host.login))
    emit("update:modelValue", [...props.modelValue, host]);
  query.value = "";
  results.value = [];
}
function remove(login: string) {
  emit(
    "update:modelValue",
    props.modelValue.filter((h) => h.login !== login),
  );
}
</script>
<template>
  <div class="host-picker">
    <ul class="tags" data-testid="hosts">
      <li v-for="host in modelValue" :key="host.login" class="tag">
        {{ host.name ?? host.login }}
        <button type="button" class="link" :aria-label="t('app.remove')" @click="remove(host.login)">
          ×
        </button>
      </li>
    </ul>
    <div class="field">
      <label for="host-search">{{ t("app.admin.host_search") }}</label>
      <input id="host-search" v-model="query" autocomplete="off" @input="search" />
    </div>
    <LoadFailed v-if="failure" :error="failure" @retry="search" />
    <ul v-if="results.length" class="choices">
      <li v-for="host in results" :key="host.login">
        <button type="button" class="link" @click="add(host)">
          {{ host.name }}<span v-if="host.department" class="muted"> — {{ host.department }}</span>
        </button>
      </li>
    </ul>
  </div>
</template>
