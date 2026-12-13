<script setup lang="ts">
import { onMounted, ref, watch } from "vue";
import { INTERNAL_KEY_PATTERN, internalKeyFrom } from "@/lib/internalKey";
import AdvancedKey from "@/app/components/AdvancedKey.vue";
import { useI18n } from "vue-i18n";
import { useRouter } from "vue-router";
import { api, errorMessage } from "@/lib/api";
import type { VisitorTypeRow } from "@/app/types";
import LoadFailed from "@/components/LoadFailed.vue";
// Types de visiteurs de l'entité (ADM-04) : parcours et nombre de champs.
const { t } = useI18n();
const router = useRouter();
const types = ref<VisitorTypeRow[]>([]);
const error = ref<string | null>(null);
// Lecture qui échoue (DISP-02, lot C du 28/11) : « Réponse non reçue » et « Réessayer », jamais une page muette.
const loadError = ref<unknown>(null);
const newKey = ref("");
const newName = ref("");
// Identifiant proposé d'après le nom tant que l'administrateur ne l'a pas modifié (point 21, 27/11).
let proposedKey = "";
watch(newName, (name) => {
  if (newKey.value && newKey.value !== proposedKey) return;
  newKey.value = proposedKey = internalKeyFrom(name);
});
async function load() {
  try {
    types.value = (await api<{ visitor_types: VisitorTypeRow[] }>("/app/admin/visitor_types")).visitor_types;
    loadError.value = null;
  } catch (e) {
    loadError.value = e;
  }
}
onMounted(load);
async function create() {
  error.value = null;
  try {
    const created = (
      await api<{ visitor_type: VisitorTypeRow }>("/app/admin/visitor_types", {
        method: "POST",
        body: JSON.stringify({ visitor_type: { key: newKey.value, name_i18n: { fr: newName.value } } }),
      })
    ).visitor_type;
    await router.push(`/admin/visitor_types/${created.public_id}`);
  } catch (e) {
    error.value = errorMessage(e, t("common.error"), t("app.forbidden"));
  }
}
</script>
<template>
  <section class="panel">
    <h1>{{ t("app.admin.visitor_types") }}</h1>
    <LoadFailed v-if="loadError" :error="loadError" @retry="load" />
    <table v-if="types.length" class="table" data-testid="visitor-types">
      <thead>
        <tr>
          <th>{{ t("app.admin.type_name") }}</th>
          <th>{{ t("app.admin.flow") }}</th>
          <th>{{ t("app.admin.fields") }}</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="type in types" :key="type.public_id">
          <td>
            <RouterLink :to="`/admin/visitor_types/${type.public_id}`">{{ type.name }}</RouterLink>
          </td>
          <td>{{ type.journey_summary.map((s) => t(`app.admin.screens.${s}`)).join(" → ") }}</td>
          <td>{{ type.fields_count }}</td>
        </tr>
      </tbody>
    </table>
    <form class="form form--inline" @submit.prevent="create">
      <div class="field">
        <label for="type-name">{{ t("app.admin.type_name") }} (FR)</label>
        <input id="type-name" v-model="newName" required maxlength="120" />
      </div>
      <AdvancedKey
        id="type-key"
        v-model="newKey"
        :label="t('app.admin.type_key')"
        :pattern="INTERNAL_KEY_PATTERN"
        required
      />
      <button type="submit" class="button button--small">{{ t("app.admin.new_type") }}</button>
      <!-- Refus à côté du bouton ; le succès ouvre la fiche du nouveau type. -->
      <p v-if="error" role="alert" class="flash flash--alert">{{ error }}</p>
    </form>
  </section>
</template>
