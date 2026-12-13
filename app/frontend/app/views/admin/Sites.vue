<script setup lang="ts">
import { onMounted, ref } from "vue";
import { useI18n } from "vue-i18n";
import { api } from "@/lib/api";
import type { SiteRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Sites de l'entité (ADM-02) : un site partagé est signalé sans nommer les autres entités.
const { t } = useI18n();
const sites = ref<SiteRow[]>([]);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
async function load() {
  try {
    sites.value = (await api<{ sites: SiteRow[] }>("/app/admin/sites")).sites;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
onMounted(load);
</script>
<template>
  <section class="panel">
    <div class="panel__head">
      <h1>{{ t("app.admin.sites") }}</h1>
      <RouterLink class="button button--small" to="/admin/sites/new">{{
        t("app.admin.new_site")
      }}</RouterLink>
    </div>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <table v-if="sites.length" class="table" data-testid="sites">
      <thead>
        <tr>
          <th>{{ t("app.admin.site_name") }}</th>
          <th>{{ t("app.admin.time_zone") }}</th>
          <th>{{ t("app.admin.status") }}</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="site in sites" :key="site.public_id">
          <td>
            <RouterLink :to="`/admin/sites/${site.public_id}`">{{ site.name }}</RouterLink>
          </td>
          <td>{{ site.time_zone }}</td>
          <td>
            <span v-if="site.default_site" class="tag">{{ t("app.admin.default_site") }}</span>
            <span v-if="site.shared" class="tag">{{ t("app.admin.shared") }}</span>
          </td>
        </tr>
      </tbody>
    </table>
  </section>
</template>
