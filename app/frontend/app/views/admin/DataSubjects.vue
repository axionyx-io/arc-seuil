<script setup lang="ts">
import { formatInAppZone } from "@/lib/datetime";
import ScrollRegion from "@/app/components/ScrollRegion.vue";
import { ref } from "vue";
import { useI18n } from "vue-i18n";
import { api, errorMessage } from "@/lib/api";
import type { DataSubjectRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Demandes des personnes (RGPD-04) : retrouver un visiteur de l'entité (nom, nom complet ou entreprise, en entier),
// exporter toutes ses données, les effacer en une opération après confirmation explicite. Tout est journalisé.
const { t, locale } = useI18n();
const query = ref("");
const subjects = ref<DataSubjectRow[] | null>(null);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const notice = ref<string | null>(null);
async function search() {
  error.value = null;
  notice.value = null;
  try {
    subjects.value = (
      await api<{ subjects: DataSubjectRow[] }>(
        `/app/admin/data_subjects?q=${encodeURIComponent(query.value)}`,
      )
    ).subjects;
    loadError.value = null;
  } catch (e) {
    subjects.value = null; // jamais « Aucune personne trouvée » ni la liste d'une recherche précédente sous l'alerte
    loadError.value = e;
  }
}
async function erase(subject: DataSubjectRow) {
  if (window.prompt(t("app.data_subjects.confirm_erase", { name: subject.name })) !== "EFFACER") return;
  try {
    await api(`/app/admin/data_subjects/${subject.public_id}`, {
      method: "DELETE",
      body: JSON.stringify({ confirm: "erase" }),
    });
    await search(); // la liste rafraîchie efface les messages : la confirmation est posée ensuite
    notice.value = t("app.data_subjects.erased");
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
function day(iso: string | null) {
  return iso ? formatInAppZone(iso, locale.value, { dateStyle: "medium" }) : "—";
}
</script>
<template>
  <section class="panel" data-testid="data-subjects">
    <h1>{{ t("app.data_subjects.title") }}</h1>
    <p class="muted">{{ t("app.data_subjects.intro") }}</p>
    <LoadFailed v-if="loadError" :error="loadError" @retry="search" />
    <form class="filters" @submit.prevent="search">
      <label>
        {{ t("app.data_subjects.search") }}
        <input v-model="query" name="q" required minlength="2" autocomplete="off" />
      </label>
      <button type="submit" class="button button--small">{{ t("app.data_subjects.find") }}</button>
    </form>
    <!-- En tête des résultats : la personne effacée quitte la liste. -->
    <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    <p v-if="notice" role="status" class="flash flash--notice">{{ notice }}</p>
    <p v-if="subjects && subjects.length === 0" class="muted">{{ t("app.data_subjects.none") }}</p>
    <ScrollRegion v-if="subjects?.length" :label="t('app.data_subjects.title')">
      <table class="table" data-testid="subject-rows">
        <thead>
          <tr>
            <th>{{ t("app.watchlist.person") }}</th>
            <th>{{ t("app.data_subjects.visits") }}</th>
            <th>{{ t("app.data_subjects.last_visit") }}</th>
            <th>
              <span class="visually-hidden">{{ t("app.desk.actions") }}</span>
            </th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="subject in subjects" :key="subject.public_id">
            <td>
              {{ subject.name }}<span v-if="subject.company" class="muted"> ({{ subject.company }})</span>
            </td>
            <td>{{ subject.visits }}</td>
            <td>{{ day(subject.last_visit) }}</td>
            <td>
              <a
                class="button button--small"
                :href="`/app/admin/data_subjects/${subject.public_id}/export`"
                download
              >
                {{ t("app.data_subjects.export") }}
              </a>
              <a
                class="button button--small"
                :href="`/app/admin/data_subjects/${subject.public_id}/export.pdf`"
                download
              >
                {{ t("app.data_subjects.export_pdf") }}
              </a>
              <a
                class="button button--small"
                :href="`/app/admin/data_subjects/${subject.public_id}/export.zip`"
                download
              >
                {{ t("app.data_subjects.export_zip") }}
              </a>
              <button type="button" class="button button--small button--danger" @click="erase(subject)">
                {{ t("app.data_subjects.erase") }}
              </button>
            </td>
          </tr>
        </tbody>
      </table>
    </ScrollRegion>
    <p class="muted small">{{ t("app.data_subjects.limits") }}</p>
  </section>
</template>
